import SwiftUI

/// Loads and words the clip-usage row; pure so a failed read can be tested.
enum StorageUsageLoad {
    /// Runs `read`; a failure becomes a message instead of an empty row.
    static func load(_ read: () throws -> StorageUsage) -> (usage: StorageUsage?, error: String?) {
        do { return (try read(), nil) } catch {
            ClippyLog.error("Storage usage unavailable: \(error)", category: ClippyLog.storage)
            return (nil, "Could not read usage: \(error.localizedDescription)")
        }
    }

    /// Runs `read` on a background task so the main thread never waits on the database queue.
    static func loadOffMain(_ read: @escaping @Sendable () throws -> StorageUsage) async -> (usage: StorageUsage?, error: String?) {
        await Task.detached(priority: .userInitiated) { load(read) }.value
    }

    /// Text for the "In use" row.
    static func detail(usage: StorageUsage?, error: String?) -> String {
        if let error { return error }
        guard let usage else { return "Counting\u{2026}" }
        return "\(usage.count.formatted()) of \(usage.ceiling.formatted())"
    }
}

/// The total-clips limit and current usage rows, placed inside the History "Limits" section.
struct DataStorageSection: View {
    @Environment(\.clippyTokens) private var tokens
    @State private var ceiling = StorageCeiling.current
    @State private var usage: StorageUsage?
    @State private var usageError: String?
    @State private var loadTask: Task<Void, Never>?

    /// Creates the section.
    init() {}

    var body: some View {
        Group {
            LabeledContent("Total clips, including categories") {
                Stepper(value: $ceiling, in: StorageCeiling.minimum...1_000_000, step: 500) {
                    Text("\(ceiling.formatted()) clips").monospacedDigit().frame(minWidth: 110, alignment: .trailing)
                }
                .onChange(of: ceiling) { _, value in
                    // A pane reset re-reads the stored value into `ceiling`; writing it back would recreate the key.
                    guard value != StorageCeiling.current else { return }
                    StorageCeiling.current = value
                    reloadUsage()
                }
            }
            LabeledContent("In use") {
                HStack(spacing: 6) {
                    if usage?.isNearCeiling == true {
                        Label("Near limit", systemImage: "exclamationmark.triangle.fill").foregroundStyle(tokens.warning)
                    }
                    Text(StorageUsageLoad.detail(usage: usage, error: usageError)).monospacedDigit()
                        .foregroundStyle(usageError == nil ? Color.primary : tokens.danger)
                }
            }
        }
        .onSettingsPaneActivated(reloadUsage)
        .onDisappear { loadTask?.cancel() }
        // "Reset this pane" and Import rewrite storage.clipCeiling behind the stepper's back.
        .onChange(of: AppSettings.shared.storageRevision) { _, _ in
            ceiling = StorageCeiling.current
            reloadUsage()
        }
    }

    /// Reads the count off the main thread; a newer reload cancels an older one still in flight.
    private func reloadUsage() {
        loadTask?.cancel()
        loadTask = Task {
            let loaded = await StorageUsageLoad.loadOffMain { try ClipDatabase.shared.storageUsage() }
            guard !Task.isCancelled else { return }
            usage = loaded.usage
            usageError = loaded.error
        }
    }
}
