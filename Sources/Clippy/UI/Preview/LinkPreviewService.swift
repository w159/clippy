import Foundation
import LinkPresentation
import AppKit

/// Fetches link metadata. Injected so tests never touch the network.
protocol LinkMetadataFetching: Sendable {
    /// Returns metadata for the URL or throws; must honour `timeout`.
    func fetch(_ url: URL, timeout: TimeInterval) async throws -> LinkPreviewMetadata
}

/// Production fetcher backed by `LPMetadataProvider`. NETWORK: sends the URL to its host.
struct LPLinkMetadataFetcher: LinkMetadataFetching {
    // Main-actor isolated: `LPMetadataProvider` is created and driven from the main thread.
    @MainActor
    func fetch(_ url: URL, timeout: TimeInterval) async throws -> LinkPreviewMetadata {
        let provider = LPMetadataProvider()
        provider.timeout = timeout
        // cancel() makes the provider fail with metadataFetchCancelled and stops the WebKit load.
        nonisolated(unsafe) let cancellable = provider
        let meta = try await withTaskCancellationHandler {
            try await provider.startFetchingMetadata(for: url)
        } onCancel: {
            Task { @MainActor in cancellable.cancel() }
        }
        var png: Data?
        if let icon = meta.iconProvider {
            png = await withCheckedContinuation { continuation in
                _ = icon.loadObject(ofClass: NSImage.self) { object, _ in
                    let tiff = (object as? NSImage)?.tiffRepresentation
                    continuation.resume(returning: tiff.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
                }
            }
        }
        return LinkPreviewMetadata(url: url.absoluteString, title: meta.title, host: url.host ?? "", iconPNG: png,
                                   fetchedAt: Date())
    }
}

/// Counting gate: at most `limit` holders; extra callers queue FIFO and can be cancelled while waiting.
@MainActor
final class FetchGate {
    private let limit: Int
    private var running = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    init(limit: Int) { self.limit = limit }

    func acquire() async throws {
        if running < limit { running += 1; return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiters.append((id, $0)) }
        } onCancel: {
            Task { @MainActor in self.cancelWaiter(id) }
        }
    }

    /// Hands the slot to the next waiter, or frees it.
    func release() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().continuation.resume() }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}

/// Gatekeeper + cache in front of a fetcher. Order: opt-in, sensitivity, URL sanitising, host policy,
/// memory cache, failure memory, shared in-flight fetch (disk cache, then network).
@MainActor
final class LinkPreviewService {
    /// Seconds before a fetch is abandoned.
    static let timeout: TimeInterval = 5
    /// Seconds a failed URL is left alone.
    static let failureTTL: TimeInterval = 15 * 60
    /// Fetches allowed in flight across the app.
    static let maxConcurrentFetches = 2
    /// Process-wide instance using the real fetcher and preferences.
    static let shared = LinkPreviewService()

    /// One shared fetch per URL; the task is cancelled when the last waiter leaves.
    @MainActor private final class Flight {
        var waiters = 0
        var task: Task<LinkPreviewMetadata?, Never>?
    }

    private let fetcher: LinkMetadataFetching
    private let cache: LinkPreviewCache
    private let isEnabled: () -> Bool
    private let allow: () -> [String]
    private let deny: () -> [String]
    private let now: () -> Date
    private let gate = FetchGate(limit: LinkPreviewService.maxConcurrentFetches)
    /// Serial queue keeping every disk cache access off the main actor.
    private let ioQueue = DispatchQueue(label: "clippy.linkpreview.cache", qos: .utility)
    private var inFlight: [URL: Flight] = [:]
    private var memory: [URL: LinkPreviewMetadata] = [:]
    private var failedAt: [URL: Date] = [:]

    /// Creates a service; every dependency is injectable.
    init(fetcher: LinkMetadataFetching = LPLinkMetadataFetcher(), cache: LinkPreviewCache = LinkPreviewCache(),
         isEnabled: @escaping () -> Bool = { LinkPreviewPreferences.isEnabled },
         allow: @escaping () -> [String] = { LinkPreviewPreferences.allowHosts },
         deny: @escaping () -> [String] = { LinkPreviewPreferences.denyHosts },
         now: @escaping () -> Date = Date.init) {
        self.now = now
        self.fetcher = fetcher
        self.cache = cache
        self.isEnabled = isEnabled
        self.allow = allow
        self.deny = deny
    }

    /// Metadata for the link, or nil when disabled, sensitive, unsafe, denied or the fetch failed.
    func metadata(for url: URL, sensitive: Bool) async -> LinkPreviewMetadata? {
        guard isEnabled(), !sensitive, let clean = LinkURLSanitizer.sanitized(url), let host = clean.host,
              LinkPreviewPreferences.isHostAllowed(host, allow: allow(), deny: deny()) else { return nil }
        if let hit = memory[clean] { return hit }
        if let failed = failedAt[clean], now().timeIntervalSince(failed) < Self.failureTTL { return nil }
        let flight = inFlight[clean] ?? startFlight(for: clean)
        flight.waiters += 1
        return await withTaskCancellationHandler {
            await flight.task?.value
        } onCancel: {
            Task { @MainActor in self.leave(flight, url: clean) }
        }
    }

    private func startFlight(for url: URL) -> Flight {
        let flight = Flight()
        inFlight[url] = flight
        flight.task = Task { @MainActor in
            let result = await self.load(url)
            if self.inFlight[url] === flight { self.inFlight[url] = nil }
            return result
        }
        return flight
    }

    /// A waiter went away (cancelled); the last one out cancels the fetch and drops the flight.
    private func leave(_ flight: Flight, url: URL) {
        flight.waiters -= 1
        guard flight.waiters <= 0, inFlight[url] === flight else { return }
        inFlight[url] = nil
        flight.task?.cancel()
    }

    /// Disk cache, then a gated network fetch. Failures are remembered unless the fetch was cancelled.
    private func load(_ url: URL) async -> LinkPreviewMetadata? {
        let disk = cache
        if let cached = await onDisk({ disk.entry(for: url) }) {
            remember(cached, for: url)
            return cached
        }
        do {
            try await gate.acquire()
        } catch { return nil }
        defer { gate.release() }
        do {
            let fetched = try await fetcher.fetch(url, timeout: Self.timeout)
            remember(fetched, for: url)
            await onDisk { disk.store(fetched, for: url) }
            return fetched
        } catch {
            if !Task.isCancelled { failedAt[url] = now() }
            return nil
        }
    }

    // ponytail: flat reset at 200 entries; swap for LRU if icon-heavy histories churn it.
    private func remember(_ meta: LinkPreviewMetadata, for url: URL) {
        if memory.count >= 200 { memory.removeAll() }
        memory[url] = meta
    }

    private func onDisk<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            ioQueue.async { continuation.resume(returning: work()) }
        }
    }

    /// Deletes the on-disk cache.
    func clearCache() {
        memory.removeAll()
        failedAt.removeAll()
        cache.clear()
    }

    /// Cache size in bytes.
    var cacheBytes: Int { cache.totalBytes }
}
