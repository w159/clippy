import SwiftUI

/// Text recognition (OCR) sections for the Capture pane: quality, document recognition, PDF pages, the
/// searchable text index with its delete-text confirmation, and the recognition languages.
struct OCRSettingsSections: View {
    @Environment(\.clippyTokens) private var tokens
    @Binding var notice: PaneNotice?
    @State private var level = OCRPreferences.level
    @State private var languages = OCRPreferences.languages
    @State private var pdfPages = OCRPreferences.pdfMaxPages
    @State private var documentRecognition = OCRPreferences.useDocumentRecognition
    @State private var supported: [OCRLanguage] = []
    @State private var indexEnabled = OCRIndexPreferences.isEnabled
    @State private var pending: Int?
    @State private var confirmOff = false
    @Environment(\.settingsPaneActive) private var paneActive

    private struct PendingPollKey: Hashable {
        let indexEnabled: Bool
        let paneActive: Bool
    }

    /// Creates the sections.
    init(notice: Binding<PaneNotice?>) { self._notice = notice }

    var body: some View {
        Group {
            PaneSection("Text recognition", footer: Self.recognitionNote) {
                SettingsRow(title: "Quality") {
                    ClippySegmentedPicker("Quality", selection: $level, options: [
                        SegmentOption(value: OCRPreferences.Level.fast, title: "Fast"),
                        SegmentOption(value: OCRPreferences.Level.accurate, title: "Accurate"),
                    ])
                    .onChange(of: level) { _, value in OCRPreferences.level = value }
                }
                SettingsRow(title: "Use document recognition", detail: Text("Reads paragraphs and tables when macOS provides it.")) {
                    Toggle("Use document recognition", isOn: $documentRecognition).labelsHidden()
                        .onChange(of: documentRecognition) { _, value in OCRPreferences.useDocumentRecognition = value }
                }
                SettingsRow(title: "PDF pages read", detail: Text("First \(pdfPages) page\(pdfPages == 1 ? "" : "s") of each PDF.")) {
                    Stepper("PDF pages read", value: $pdfPages, in: 1...OCRPreferences.maxPDFMaxPages).labelsHidden()
                        .onChange(of: pdfPages) { _, value in OCRPreferences.pdfMaxPages = value }
                }
                SettingsRow(title: "Search text inside images", detail: Text(progressText)) {
                    Toggle("Search text inside images", isOn: Binding(get: { indexEnabled }, set: { toggleIndex($0) })).labelsHidden()
                }
            }
            // Task and dialog modifiers sit on one section: on a Group they would apply to each child.
            // The pending count is live state: the poll stops while the kept-alive pane is hidden and restarts when it is shown.
            .task(id: PendingPollKey(indexEnabled: indexEnabled, paneActive: paneActive)) {
                if paneActive { await refreshPending() }
            }
            .confirmationDialog("Turn off OCR indexing?", isPresented: $confirmOff, titleVisibility: .visible) {
                Button("Turn Off and Delete Recognized Text", role: .destructive) { applyIndex(false, deleteText: true) }
                Button("Turn Off, Keep Text") { applyIndex(false, deleteText: false) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Deleting removes all recognized text; image search stops finding words inside images.")
            }
            PaneSection("Recognition languages", footer: OCRLanguageList.summary(languages)) {
                SettingsRow(title: "Detect automatically") {
                    Toggle("Detect automatically", isOn: Binding(get: { languages.isEmpty }, set: { auto in setAutomatic(auto) })).labelsHidden()
                }
                if !languages.isEmpty || !supported.isEmpty {
                    languageList
                }
            }
            .task {
                // Vision's language query is slow and its answer never changes: read it once per process, off main.
                let list = await OCRLanguageList.loadSupported()
                if list != supported { supported = list }
            }
        }
    }

    private static let recognitionNote = "Accurate is slower but reads small or stylized text better. Everything runs on this Mac. "
        + "Indexing recognizes text in image clips in the background so it becomes searchable; the text is stored locally and "
        + "sensitive clips are skipped. Vision loads its models on first use, so the first recognition after launch can be slow; "
        + "Clippy warms them up when the panel opens, and background indexing waits until they are ready."

    private var progressText: String {
        guard indexEnabled else { return "Off" }
        guard let pending else { return "Counting\u{2026}" }
        return pending == 0 ? "Up to date" : "\(pending)\(pending >= Self.sampleLimit ? "+" : "") image\(pending == 1 ? "" : "s") waiting"
    }

    private nonisolated static let sampleLimit = 1000

    private var languageList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(supported) { language in
                Toggle(isOn: Binding(get: { languages.contains(language.code) }, set: { _ in toggle(language.code) })) {
                    HStack {
                        Text(language.name).foregroundStyle(tokens.textPrimary)
                        Text(language.code).font(.caption).foregroundStyle(tokens.textSecondary)
                    }
                }
                .disabled(languages.isEmpty)
                .frame(minHeight: 24)
            }
        }
    }

    private func setAutomatic(_ auto: Bool) {
        languages = auto ? [] : Array(supported.prefix(1).map(\.code))
        OCRPreferences.languages = languages
    }

    private func toggle(_ code: String) {
        let next = OCRLanguageList.toggled(code, in: languages)
        guard !next.isEmpty else { notice = .info("Keep at least one language, or switch on automatic detection."); return }
        languages = next
        OCRPreferences.languages = next
    }

    private func toggleIndex(_ value: Bool) {
        if value { applyIndex(true, deleteText: false) } else { confirmOff = true }
    }

    private func applyIndex(_ value: Bool, deleteText: Bool) {
        OCRIndexer.setIndexingEnabled(value, deleteText: deleteText)
        indexEnabled = value
        notice = .success(value ? "OCR indexing turned on." : (deleteText ? "OCR indexing off; recognized text deleted." : "OCR indexing turned off."))
    }

    private func refreshPending() async {
        guard indexEnabled else { pending = nil; return }
        while !Task.isCancelled && indexEnabled {
            pending = await Task.detached { (try? ClipDatabase.shared.clipsNeedingOCR(limit: OCRSettingsSections.sampleLimit).count) ?? 0 }.value
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }
}
