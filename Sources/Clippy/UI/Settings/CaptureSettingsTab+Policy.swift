import SwiftUI

// Capture policy rows backed by CapturePreferences (UserDefaults-backed, not AppSettings).

/// Stored values behind the Capture policy rows. The rows keep a local copy for
/// editing, so a pane reset or preferences import (which only touch storage) must
/// re-read it or the next edit would write the old list back.
struct CapturePolicySnapshot: Equatable {
    var captureOnLaunch: Bool
    var clearSeconds: Int
    var deletesHistory: Bool
    var blocklist: [String]
    var overrides: [String: PasteProfiles.Mode]

    static func load() -> CapturePolicySnapshot {
        CapturePolicySnapshot(
            captureOnLaunch: CapturePreferences.captureOnLaunch,
            clearSeconds: CapturePreferences.sensitiveAutoClearSeconds,
            deletesHistory: CapturePreferences.autoClearDeletesHistory,
            blocklist: CapturePreferences.typeBlocklist,
            overrides: PasteProfiles.overrides
        )
    }
}

/// Capture-on-launch toggle.
struct CaptureLaunchRow: View {
    private let settings = AppSettings.shared
    @State private var captureOnLaunch = CapturePreferences.captureOnLaunch

    var body: some View {
        Toggle("Capture the current clipboard on launch", isOn: $captureOnLaunch)
            .settingsRow("capture.onLaunch")
            .onChange(of: captureOnLaunch) { _, value in CapturePreferences.captureOnLaunch = value }
            // reloadFromDefaults() announces after a reset or import, once storage is final.
            .onChange(of: settings.storageRevision) { _, _ in
                let stored = CapturePreferences.captureOnLaunch
                if stored != captureOnLaunch { captureOnLaunch = stored }
            }
        SettingsNote("Off by default: whatever you copied before Clippy started is not recorded.")
    }
}

/// Pasteboard types whose copies are never recorded (the single home for the type blocklist).
struct CaptureTypeBlocklistSection: View {
    private let settings = AppSettings.shared
    @State private var blocklist = CapturePreferences.typeBlocklist
    @State private var newType = ""

    var body: some View {
        Section("Ignored pasteboard types") {
            ForEach(blocklist, id: \.self) { type in
                HStack {
                    Text(type).font(.system(.caption, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle).help(type)
                    Spacer(minLength: 8)
                    Button { blocklist.removeAll { $0 == type }; CapturePreferences.typeBlocklist = blocklist } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(type)")
                }
            }
            TextField("Type identifier", text: $newType, prompt: Text("org.nspasteboard.ConcealedType"))
                .font(.system(.caption, design: .monospaced))
                .onSubmit(addType)
            SettingsNote("A copy carrying any of these pasteboard types (or a subtype) is never recorded.")
        }
        .settingsRow("capture.typeBlocklist")
        .onChange(of: settings.storageRevision) { _, _ in
            let stored = CapturePreferences.typeBlocklist
            if blocklist != stored { blocklist = stored }
        }
    }

    private func addType() {
        let trimmed = newType.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !blocklist.contains(trimmed) else { return }
        blocklist.append(trimmed)
        CapturePreferences.typeBlocklist = blocklist
        newType = ""
    }
}

/// Link cleaning on capture (CapturePreferences, not AppSettings).
struct CaptureLinksSection: View {
    private let settings = AppSettings.shared
    @State private var cleanLinks = CapturePreferences.cleanLinks

    var body: some View {
        Section("Links") {
            Toggle("Remove tracking from copied links", isOn: $cleanLinks)
                .settingsRow("capture.cleanLinks")
                .onChange(of: cleanLinks) { _, value in CapturePreferences.cleanLinks = value }
                .onChange(of: settings.storageRevision) { _, _ in
                    let stored = CapturePreferences.cleanLinks
                    if stored != cleanLinks { cleanLinks = stored }
                }
            SettingsNote("Strips utm_, fbclid, gclid and similar click trackers from a copied web link, " +
                "on the clipboard and in history. Off: links are kept as copied, and Copy Link Without Tracking " +
                "is still in the clip's actions.")
        }
    }
}
