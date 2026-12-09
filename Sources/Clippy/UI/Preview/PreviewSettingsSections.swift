import SwiftUI

/// Settings sections for previews (FEAT-09/14): preview column, link previews (opt-in) and the link cache.
/// Hosted by the Appearance pane's Form.
struct PreviewSettingsSections: View {
    @Environment(\.clippyTokens) private var tokens
    @State private var columnOn = PreviewColumnPreferences.isEnabled()
    @State private var linksOn = LinkPreviewPreferences.isEnabled
    @State private var allowText = LinkPreviewPreferences.allowHosts.joined(separator: ", ")
    @State private var denyText = LinkPreviewPreferences.denyHosts.joined(separator: ", ")
    @State private var cacheBytes = LinkPreviewService.shared.cacheBytes
    @State private var viewers: [ExternalEditorChoice] = []
    @State private var viewerID: String = ImageViewerPreference.bundleID() ?? ""

    /// Creates the sections.
    init() {}

    var body: some View {
        Group {
            Section("Images") {
                Picker("Open images with", selection: $viewerID) {
                    Text("System default").tag("")
                    ForEach(viewers) { Text($0.name).tag($0.bundleID) }
                }
                .settingsRow("preview.imageViewer")
                .onChange(of: viewerID) { _, id in ImageViewerPreference.setBundleID(id.isEmpty ? nil : id) }
                Text("Quick Look (Space) on an image clip opens a copy in this app, where you can view, mark up and export it. System default is usually Preview. Edits stay in the copy; the clip in history is unchanged.")
                    .font(.caption).foregroundStyle(tokens.textSecondary)
            }
            Section("Preview column") {
                Toggle("Show preview column when the panel is wide", isOn: $columnOn)
                    .onChange(of: columnOn) { _, value in PreviewColumnPreferences.setEnabled(value) }
                Text("Appears on the right when the panel is at least \(Int(PreviewColumnPreferences.minPanelWidth)) pt wide.")
                    .font(.caption).foregroundStyle(tokens.textSecondary)
            }
            Section("Link previews") {
                Toggle("Fetch link previews", isOn: $linksOn)
                    .onChange(of: linksOn) { _, value in LinkPreviewPreferences.isEnabled = value }
                Text(LinkPreviewPreferences.disclosure).font(.caption).foregroundStyle(tokens.textSecondary)
                Text("Never used for sensitive clips or addresses that contain credentials or token parameters.")
                    .font(.caption).foregroundStyle(tokens.textSecondary)
                // Short labels: a long placeholder-as-label wrapped to two lines and squeezed the field.
                LabeledContent("Only these sites") {
                    TextField("Only these sites", text: $allowText, prompt: Text("example.com, docs.dev"))
                        .labelsHidden().multilineTextAlignment(.trailing)
                        .onSubmit { LinkPreviewPreferences.allowHosts = Self.hosts(allowText) }
                }
                LabeledContent("Never these sites") {
                    TextField("Never these sites", text: $denyText, prompt: Text("example.com, ads.net"))
                        .labelsHidden().multilineTextAlignment(.trailing)
                        .onSubmit { LinkPreviewPreferences.denyHosts = Self.hosts(denyText) }
                }
                Text("Comma separated. Leave the first empty to allow every site not in the second list.")
                    .font(.caption).foregroundStyle(tokens.textSecondary)
                HStack {
                    Text("Cache: \(Self.cacheLabel(cacheBytes))")
                    Spacer()
                    Button("Clear Cache") {
                        LinkPreviewService.shared.clearCache()
                        cacheBytes = LinkPreviewService.shared.cacheBytes
                    }
                }
            }
        }
        .task { viewers = ImageViewerPreference.installedViewers() }
        .onDisappear {
            LinkPreviewPreferences.allowHosts = Self.hosts(allowText)
            LinkPreviewPreferences.denyHosts = Self.hosts(denyText)
        }
    }

    /// Cache size as "0 KB" rather than the formatter's default "Zero KB".
    private static func cacheLabel(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(bytes))
    }

    private static func hosts(_ text: String) -> [String] { text.split(separator: ",").map(String.init) }
}
