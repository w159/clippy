import Observation
import Synchronization
import XCTest
@testable import Clippy

@MainActor
final class PreviewLogicTests: XCTestCase {
    private func item(_ text: String) -> ClipPreviewItem {
        ClipPreviewProvider.item(for: makeTextClip(text), isSensitive: { _ in false })
    }

    func testSensitiveClipNeverCarriesContent() {
        let result = ClipPreviewProvider.item(for: makeTextClip("hunter2"), isSensitive: { _ in true })
        XCTAssertEqual(result, .masked)
    }

    func testKindSelection() {
        if case .color = item("#FF8800") {} else { XCTFail("color") }
        if case .link(let url) = item("https://example.com/a") { XCTAssertEqual(url.host, "example.com") } else { XCTFail("link") }
        if case .json = item("{\"a\": 1, \"b\": [1,2]}") {} else { XCTFail("json") }
        if case .csv = item("a,b,c\n1,2,3\n4,5,6\n") {} else { XCTFail("csv") }
        if case .text = item("just some plain words here") {} else { XCTFail("text") }
        if case .code = item("import Foundation\nfunc go() {\n    guard let x = y else { return }\n}\n") {} else { XCTFail("code") }
    }

    func testLinkWithSpacesIsNotALink() {
        XCTAssertNil(ClipPreviewProvider.singleLink("https://a.com and more"))
    }

    func testLineCapping() {
        let text = (1...100).map(String.init).joined(separator: "\n")
        let capped = ClipPreviewProvider.capLines(text, limit: 10)
        XCTAssertEqual(capped.text.split(separator: "\n").count, 10)
        XCTAssertEqual(capped.dropped, 90)
        XCTAssertEqual(ClipPreviewProvider.capLines("a\nb", limit: 10).dropped, 0)
    }

    func testCodeItemIsCapped() {
        let body = (0..<80).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        guard case .code(let text, _, let dropped) = ClipPreviewProvider.textItem("import Foundation\n" + body, lineLimit: 20) else {
            return XCTFail("expected code")
        }
        XCTAssertEqual(text.split(separator: "\n").count, 20)
        XCTAssertEqual(dropped, 61)
    }

    func testURLSanitizer() {
        XCTAssertNotNil(LinkURLSanitizer.sanitized(URL(string: "https://example.com/path?q=swift")!))
        XCTAssertNil(LinkURLSanitizer.sanitized(URL(string: "https://user:pw@example.com/")!))
        XCTAssertNil(LinkURLSanitizer.sanitized(URL(string: "https://user@example.com/")!))
        XCTAssertNil(LinkURLSanitizer.sanitized(URL(string: "https://example.com/?access_token=abc")!))
        XCTAssertNil(LinkURLSanitizer.sanitized(URL(string: "https://example.com/?X-Amz-Signature=abc")!))
        XCTAssertNil(LinkURLSanitizer.sanitized(URL(string: "https://example.com/?my_token=1")!))
        XCTAssertNil(LinkURLSanitizer.sanitized(URL(string: "ftp://example.com/")!))
        XCTAssertNil(LinkURLSanitizer.sanitized(URL(string: "file:///etc/hosts")!))
        XCTAssertNil(LinkURLSanitizer.sanitized(URL(string: "https://example.com/#frag")!)?.fragment)
    }

    func testHostPolicy() {
        XCTAssertTrue(LinkPreviewPreferences.isHostAllowed("a.example.com", allow: [], deny: []))
        XCTAssertFalse(LinkPreviewPreferences.isHostAllowed("a.example.com", allow: [], deny: ["example.com"]))
        XCTAssertFalse(LinkPreviewPreferences.isHostAllowed("other.org", allow: ["example.com"], deny: []))
        XCTAssertFalse(LinkPreviewPreferences.isHostAllowed("example.com", allow: ["example.com"], deny: ["example.com"]))
        XCTAssertEqual(LinkPreviewPreferences.normalize([" A.com", "a.com", ""]), ["a.com"])
    }

    func testColumnWidthClampAndVisibility() {
        XCTAssertEqual(PreviewColumnPreferences.clamp(10), PreviewColumnPreferences.minWidth)
        XCTAssertEqual(PreviewColumnPreferences.clamp(9000), PreviewColumnPreferences.maxWidth)
        XCTAssertEqual(PreviewColumnPreferences.clamp(.nan), PreviewColumnPreferences.defaultWidth)
        XCTAssertTrue(PreviewColumnPreferences.isVisible(panelWidth: 760, enabled: true))
        XCTAssertFalse(PreviewColumnPreferences.isVisible(panelWidth: 759, enabled: true))
        XCTAssertTrue(PreviewColumnPreferences.isVisible(panelWidth: 920, enabled: true), "visible at the new default panel width")
        XCTAssertFalse(PreviewColumnPreferences.isVisible(panelWidth: 2000, enabled: false))
    }

    func testColumnIsOnByDefaultButHonorsAnExplicitOff() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PreviewLogicTests.\(UUID().uuidString)"))
        XCTAssertTrue(PreviewColumnPreferences.isEnabled(defaults))
        PreviewColumnPreferences.setEnabled(false, defaults: defaults)
        XCTAssertFalse(PreviewColumnPreferences.isEnabled(defaults))
    }

    /// The panel reads the preview-column flag through `PreviewColumnSetting`. The `@AppStorage` it replaced re-ran
    /// the whole panel body on any UserDefaults write (CI `_printChanges` showed "ClipListView:
    /// _previewColumnEnabled changed." on a search keystroke). This pins that an unrelated write and a same-value
    /// rewrite notify nobody, and that a real change notifies once and is read live.
    func testPreviewColumnSettingNotifiesOnlyOnRealChange() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PreviewLogicTests.\(UUID().uuidString)"))
        let setting = PreviewColumnSetting(defaults: defaults)
        XCTAssertTrue(setting.isEnabled)

        let counter = ObservationCounter()
        withObservationTracking { _ = setting.isEnabled } onChange: { counter.increment() }
        defaults.set("x", forKey: "unrelated.key")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(counter.count, 0, "an unrelated key write must not fire the observer")
        XCTAssertTrue(setting.isEnabled)

        PreviewColumnPreferences.setEnabled(true, defaults: defaults)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(counter.count, 0, "rewriting the same value must not fire the observer")

        PreviewColumnPreferences.setEnabled(false, defaults: defaults)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(counter.count, 1, "a changed enabled value must fire the observer once")
        XCTAssertFalse(setting.isEnabled)
    }

    /// Tight space collapses the sidebar to its rail instead of squeezing the list.
    func testSidebarCollapsesForPreviewBeforeListGetsTooNarrow() {
        XCTAssertFalse(SidebarMetrics.collapsesForPreview(panelWidth: 920, reservedWidth: 300, sidebarWidth: 176))
        XCTAssertFalse(SidebarMetrics.collapsesForPreview(panelWidth: 760, reservedWidth: 260, sidebarWidth: 168),
                       "the default panel keeps the expanded sidebar beside the detail pane")
        XCTAssertTrue(SidebarMetrics.collapsesForPreview(panelWidth: 760, reservedWidth: 300, sidebarWidth: 176))
        XCTAssertFalse(SidebarMetrics.collapsesForPreview(panelWidth: 760, reservedWidth: 300, sidebarWidth: SidebarMetrics.railWidth))
        XCTAssertFalse(SidebarMetrics.collapsesForPreview(panelWidth: 300, reservedWidth: 0, sidebarWidth: 176), "no preview, no forced rail")
    }

    @MainActor
    func testSavedPanelSizeFrom240GoesBackToTheNewDefaultOnce() throws {
        let suite = "PanelLower.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(920.0, forKey: AppSettings.Keys.panelWidth)
        defaults.set(560.0, forKey: AppSettings.Keys.panelHeight)
        AppSettings.lowerBumpedPanelSize(defaults)
        XCTAssertEqual(defaults.double(forKey: AppSettings.Keys.panelWidth), 760)
        XCTAssertEqual(defaults.double(forKey: AppSettings.Keys.panelHeight), 480)
        defaults.set(920.0, forKey: AppSettings.Keys.panelWidth)  // the user resizes to the old default on purpose
        defaults.set(560.0, forKey: AppSettings.Keys.panelHeight)
        AppSettings.lowerBumpedPanelSize(defaults)
        XCTAssertEqual(defaults.double(forKey: AppSettings.Keys.panelWidth), 920, "second run changes nothing")
        XCTAssertEqual(defaults.double(forKey: AppSettings.Keys.panelHeight), 560)
    }

    @MainActor
    func testAnyOtherSavedPanelSizeIsKept() throws {
        for (width, height) in [(640.0, 480.0), (700.0, 520.0), (920.0, 600.0), (1200.0, 900.0), (900.0, 560.0)] {
            let suite = "PanelKeep.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(width, forKey: AppSettings.Keys.panelWidth)
            defaults.set(height, forKey: AppSettings.Keys.panelHeight)
            AppSettings.lowerBumpedPanelSize(defaults)
            XCTAssertEqual(defaults.double(forKey: AppSettings.Keys.panelWidth), width)
            XCTAssertEqual(defaults.double(forKey: AppSettings.Keys.panelHeight), height)
        }
    }

    func testColumnWidthPersistence() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PreviewLogicTests.\(UUID().uuidString)"))
        XCTAssertEqual(PreviewColumnPreferences.width(defaults), PreviewColumnPreferences.defaultWidth)
        PreviewColumnPreferences.setWidth(9999, defaults: defaults)
        XCTAssertEqual(PreviewColumnPreferences.width(defaults), PreviewColumnPreferences.maxWidth)
    }

    func testTempFilesArePrivateAndCleanedUp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qltest-\(UUID().uuidString)")
        let files = QuickLookTempFiles(directory: dir)
        let copy = try files.materialize(data: Data("x".utf8), name: "../evil/name.txt")
        XCTAssertEqual(copy.deletingLastPathComponent().path, dir.path)
        let perms = try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)
        files.cleanUp()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }
}

// MARK: - Link cache and service

private struct FakeFetcher: LinkMetadataFetching {
    let counter: Counter
    final class Counter: Sendable {
        private let value = Mutex(0)
        var calls: Int { value.withLock { $0 } }
        func increment() { value.withLock { $0 += 1 } }
    }
    func fetch(_ url: URL, timeout: TimeInterval) async throws -> LinkPreviewMetadata {
        counter.increment()
        return LinkPreviewMetadata(url: url.absoluteString, title: "T", host: url.host ?? "", iconPNG: nil, fetchedAt: Date(timeIntervalSince1970: 1000))
    }
}

@MainActor
final class LinkPreviewCacheTests: XCTestCase {
    private var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("lpc-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func meta(_ name: String, at seconds: TimeInterval) -> LinkPreviewMetadata {
        LinkPreviewMetadata(url: "https://\(name)", title: name, host: name, iconPNG: Data(count: 400), fetchedAt: Date(timeIntervalSince1970: seconds))
    }

    func testOldestEvictedWhenOverCap() {
        let cache = LinkPreviewCache(directory: dir, maxBytes: 1500, maxAge: 1_000_000, now: { Date(timeIntervalSince1970: 100) })
        for (index, name) in ["a.com", "b.com", "c.com", "d.com"].enumerated() {
            cache.store(meta(name, at: Double(index)), for: URL(string: "https://\(name)")!)
        }
        XCTAssertLessThanOrEqual(cache.totalBytes, 1500)
        XCTAssertNil(cache.entry(for: URL(string: "https://a.com")!))
        XCTAssertNotNil(cache.entry(for: URL(string: "https://d.com")!))
    }

    func testExpiryUsesInjectedClock() {
        var clock = Date(timeIntervalSince1970: 100)
        let cache = LinkPreviewCache(directory: dir, maxBytes: 10_000, maxAge: 60, now: { clock })
        let url = URL(string: "https://a.com")!
        cache.store(meta("a.com", at: 100), for: url)
        XCTAssertNotNil(cache.entry(for: url))
        clock = Date(timeIntervalSince1970: 161)
        XCTAssertNil(cache.entry(for: url))
        XCTAssertEqual(cache.count, 0)
    }

    func testServiceGates() async {
        let counter = FakeFetcher.Counter()
        let cache = LinkPreviewCache(directory: dir, maxBytes: 10_000, maxAge: 1_000_000, now: { Date(timeIntervalSince1970: 1001) })
        var enabled = false
        let service = LinkPreviewService(fetcher: FakeFetcher(counter: counter), cache: cache, isEnabled: { enabled }, allow: { [] }, deny: { ["blocked.com"] })
        let url = URL(string: "https://example.com/a")!
        let disabled = await service.metadata(for: url, sensitive: false)
        XCTAssertNil(disabled)
        enabled = true
        let sensitive = await service.metadata(for: url, sensitive: true)
        XCTAssertNil(sensitive)
        let creds = await service.metadata(for: URL(string: "https://u:p@example.com/")!, sensitive: false)
        XCTAssertNil(creds)
        let tokenURL = await service.metadata(for: URL(string: "https://example.com/?token=x")!, sensitive: false)
        XCTAssertNil(tokenURL)
        let denied = await service.metadata(for: URL(string: "https://blocked.com/")!, sensitive: false)
        XCTAssertNil(denied)
        XCTAssertEqual(counter.calls, 0)
        let first = await service.metadata(for: url, sensitive: false)
        let second = await service.metadata(for: url, sensitive: false)
        XCTAssertEqual(first?.title, "T")
        XCTAssertEqual(second?.title, "T")
        XCTAssertEqual(counter.calls, 1)
    }
}

// MARK: - Link service bounds

/// Fetcher whose fetches stay open until `open()`. Tracks calls, concurrency high-water mark and cancels.
private final class GatedFetcher: LinkMetadataFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls = 0, _inFlight = 0, _maxInFlight = 0, _cancels = 0, _open = false
    var failing = false
    var calls: Int { lock.withLock { _calls } }
    var inFlight: Int { lock.withLock { _inFlight } }
    var maxInFlight: Int { lock.withLock { _maxInFlight } }
    var cancels: Int { lock.withLock { _cancels } }
    func open() { lock.withLock { _open = true } }

    func fetch(_ url: URL, timeout: TimeInterval) async throws -> LinkPreviewMetadata {
        lock.withLock { _calls += 1; _inFlight += 1; _maxInFlight = max(_maxInFlight, _inFlight) }
        defer { lock.withLock { _inFlight -= 1 } }
        try await withTaskCancellationHandler {
            while !lock.withLock({ _open }) { try await Task.sleep(nanoseconds: 2_000_000) }
        } onCancel: { lock.withLock { _cancels += 1 } }
        if failing { throw URLError(.cannotFindHost) }
        return LinkPreviewMetadata(url: url.absoluteString, title: "T", host: url.host ?? "", iconPNG: nil, fetchedAt: Date(timeIntervalSince1970: 1000))
    }
}

@MainActor
final class LinkPreviewServiceBoundsTests: XCTestCase {
    private var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("lps-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func service(_ fetcher: GatedFetcher, now: @escaping () -> Date = Date.init) -> LinkPreviewService {
        LinkPreviewService(fetcher: fetcher, cache: LinkPreviewCache(directory: dir, maxBytes: 100_000, maxAge: 1_000_000_000, now: { Date(timeIntervalSince1970: 1001) }),
                           isEnabled: { true }, allow: { [] }, deny: { [] }, now: now)
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertTrue(condition(), what)
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 80_000_000) }

    func testConcurrentCallsForOneURLShareOneFetch() async {
        let fetcher = GatedFetcher()
        let svc = service(fetcher)
        let url = URL(string: "https://example.com/a")!
        let tasks = (0..<10).map { _ in Task { await svc.metadata(for: url, sensitive: false) } }
        await waitUntil("first fetch starts") { fetcher.calls >= 1 }
        await settle()
        fetcher.open()
        for task in tasks { let meta = await task.value; XCTAssertEqual(meta?.title, "T") }
        XCTAssertEqual(fetcher.calls, 1)
    }

    func testDistinctURLsNeverExceedTwoInFlight() async {
        let fetcher = GatedFetcher()
        let svc = service(fetcher)
        let tasks = (0..<6).map { index in Task { await svc.metadata(for: URL(string: "https://example.com/\(index)")!, sensitive: false) } }
        await waitUntil("two fetches in flight") { fetcher.inFlight >= 2 }
        await settle()
        XCTAssertLessThanOrEqual(fetcher.maxInFlight, 2)
        fetcher.open()
        for task in tasks { _ = await task.value }
        XCTAssertEqual(fetcher.calls, 6)
        XCTAssertLessThanOrEqual(fetcher.maxInFlight, 2)
    }

    func testFailureIsNotRefetchedUntilNegativeTTLPasses() async {
        let fetcher = GatedFetcher()
        fetcher.failing = true
        fetcher.open()
        var clock = Date(timeIntervalSince1970: 5000)
        let svc = service(fetcher, now: { clock })
        let url = URL(string: "https://example.com/dead")!
        let first = await svc.metadata(for: url, sensitive: false)
        XCTAssertNil(first)
        clock = Date(timeIntervalSince1970: 5000 + 14 * 60)
        let second = await svc.metadata(for: url, sensitive: false)
        XCTAssertNil(second)
        XCTAssertEqual(fetcher.calls, 1)
        clock = Date(timeIntervalSince1970: 5000 + 16 * 60)
        _ = await svc.metadata(for: url, sensitive: false)
        XCTAssertEqual(fetcher.calls, 2)
    }

    func testCancellingTheOnlyWaiterCancelsTheFetch() async {
        let fetcher = GatedFetcher()
        let svc = service(fetcher)
        let task = Task { await svc.metadata(for: URL(string: "https://example.com/gone")!, sensitive: false) }
        await waitUntil("fetch starts") { fetcher.calls == 1 }
        task.cancel()
        await waitUntil("fetch cancelled") { fetcher.cancels == 1 }
        _ = await task.value
    }
}

// MARK: - Smart collection selection

private final class FakeSource: SmartCollectionSource {
    var items: [SmartCollection]
    init(_ items: [SmartCollection]) { self.items = items }
    func collections() throws -> [SmartCollection] { items }
    func count(matching rule: SmartCollectionRule, limit: Int) throws -> Int { min(limit, rule.newerThanDays ?? 0) }
    func clips(matching rule: SmartCollectionRule, limit: Int) throws -> [Clip] { [makeTextClip("x")] }
    func delete(id: Int64) throws { items.removeAll { $0.id == id } }
}

@MainActor
final class SmartCollectionSelectionTests: XCTestCase {
    private func collection(_ id: Int64, days: Int) -> SmartCollection {
        var rule = SmartCollectionRule()
        rule.newerThanDays = days
        return SmartCollection(id: id, name: "C\(id)", rule: rule, sortOrder: Int(id))
    }

    func testSelectToggleAndActiveRule() {
        let model = SmartCollectionSelection(source: FakeSource([collection(1, days: 5), collection(2, days: 5000)]))
        model.reload()
        XCTAssertNil(model.activeRule)
        model.toggle(1)
        XCTAssertEqual(model.activeRule?.newerThanDays, 5)
        XCTAssertEqual(model.selectedClips().count, 1)
        model.toggle(1)
        XCTAssertNil(model.selectedID)
    }

    func testCountsAndCap() {
        let model = SmartCollectionSelection(source: FakeSource([collection(1, days: 5), collection(2, days: 5000)]))
        model.reload()
        XCTAssertEqual(model.countLabel(for: 1), "5")
        XCTAssertEqual(model.countLabel(for: 2), "999+")
    }

    func testDeleteClearsSelection() {
        let model = SmartCollectionSelection(source: FakeSource([collection(1, days: 5), collection(2, days: 3)]))
        model.reload()
        model.toggle(2)
        model.delete(2)
        XCTAssertNil(model.selectedID)
        XCTAssertEqual(model.collections.map(\.id), [1])
    }
}
