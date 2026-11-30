import SwiftUI

/// History settings: how much history is kept, the storage ceiling, categories and pins, smart collections, retention.
struct HistorySettingsPane: View {
    @State private var notice: PaneNotice?

    /// Creates the pane.
    init() {}

    var body: some View {
        PaneScroll(title: "History", notice: $notice) {
            HistoryLimitSection()
            DataStorageSection()
            CategoriesPinsSection()
            DataSmartCollectionsSection(notice: $notice)
            SecurityRetentionSection(notice: $notice)
        }
    }
}

/// History size and the multiple-category rule.
struct HistoryLimitSection: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Section("History") {
            LabeledContent("Keep at most") {
                Stepper(value: $settings.maxHistoryItems, in: 50...10000, step: 50) {
                    Text("\(settings.maxHistoryItems) items").monospacedDigit().frame(minWidth: 110, alignment: .trailing)
                }
            }
            .settingsRow("general.maxHistory")
            SettingsNote("Clips in categories never count against the cap and survive Clear Unpinned History.")
            Toggle("Allow a clip in multiple categories", isOn: $settings.allowMultipleCategories)
                .settingsRow("general.multiCategory")
                .help("Off: filing a clip into a category removes it from any other category.")
        }
    }
}

/// The clippy.toml archive of categories and pinned clips.
struct CategoriesPinsSection: View {
    @State private var archiveResult: String?

    var body: some View {
        Section("Categories and pins") {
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
