import SwiftUI

/// History settings: how much history is kept, the storage ceiling, categories and pins, smart collections, retention.
struct HistorySettingsPane: View {
    @State private var notice: PaneNotice?

    /// Creates the pane.
    init() {}

    var body: some View {
        PaneScroll(title: "History", notice: $notice) {
            HistoryLimitSection()
            CategoriesPinsSection()
            DataSmartCollectionsSection(notice: $notice)
            SecurityRetentionSection(notice: $notice)
        }
    }
}

/// The history limit and the total-clips limit, explained together.
struct HistoryLimitSection: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        PaneSection("Limits", footer: Self.limitsNote) {
            LabeledContent("Keep at most") {
                Stepper(value: $settings.maxHistoryItems, in: 50...10000, step: 50) {
                    Text("\(settings.maxHistoryItems.formatted()) clips").monospacedDigit().frame(minWidth: 110, alignment: .trailing)
                }
            }
            .settingsRow("general.maxHistory")
            DataStorageSection()
        }
    }

    private static let limitsNote = "History keeps the newest clips up to the first limit. Clips in categories do not count "
        + "toward it and survive Clear Unpinned History. The total limit covers every clip; when it is reached, the oldest "
        + "uncategorized clips are removed. Clippy warns at \(Int(StorageCeiling.warningFraction * 100))% so you can raise "
        + "the limit or clean up first."
}

/// The clippy.toml archive of categories and pinned clips.
struct CategoriesPinsSection: View {
    @Bindable private var settings = AppSettings.shared
    @State private var archiveResult: String?

    var body: some View {
        Section("Categories and pins") {
            Toggle("Allow a clip in multiple categories", isOn: $settings.allowMultipleCategories)
                .settingsRow("general.multiCategory")
                .help("Off: filing a clip into a category removes it from any other category.")
            LabeledContent("Pinned archive") {
                HStack {
                    Button("Export\u{2026}") { if let result = SettingsFileExport.exportTOML() { archiveResult = result } }
                        .help("Export clippy.toml")
                    Button("Import\u{2026}") { if let result = SettingsFileExport.importTOML() { archiveResult = result } }
                        .help("Import clippy.toml")
                }
            }
            .settingsRow("integrations.archive")
            if let archiveResult { SettingsNote(archiveResult) }
            SettingsNote("clippy.toml is a human-readable file of every category (name, color, icon, order) and the clips pinned into " +
                "it. Edit it in any text editor and re-import to make bulk changes. Importing is non-destructive: it adds and " +
                "updates, never clears.")
        }
    }
}

#Preview("History settings") { HistorySettingsPane().clippyDesignSystem().frame(width: 640, height: 800) }
