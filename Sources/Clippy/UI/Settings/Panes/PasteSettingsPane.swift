import SwiftUI

// The Paste pane: how a clip is pasted, per-app paste behavior, and the paste stack.

struct PasteSettingsPane: View {
    var body: some View {
        Form {
            PastingSettingsSection()
            PasteProfilesSection()
            PasteStackSettingsSections()
            SettingsPaneActionsSection()
        }
        .formStyle(.grouped)
    }
}

/// Plain-text default, history order, click behavior and keystroke typing.
struct PastingSettingsSection: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Section("Pasting") {
            Toggle("Paste as plain text by default", isOn: $settings.pastePlainTextByDefault).settingsRow("general.plainText")
            // The Shift+Return note belongs to the plain-text toggle above.
            SettingsNote("Shift+Return in the panel always pastes in the non-default mode.")
            Toggle("Move pasted item to top of history", isOn: $settings.movePastedItemToTop).settingsRow("general.moveToTop")
            Toggle(SettingsCopy.clickCopyOnlyTitle, isOn: $settings.clickCopyOnly).settingsRow("general.clickCopyOnly")
            SettingsNote("A single click only selects. Off by default: double-click or Return pastes into the active app.")
            Picker("Keystroke typing speed", selection: $settings.keystrokeSpeed) {
                ForEach(KeystrokeSpeed.allCases) { Text($0.label).tag($0) }
            }
            .settingsRow("general.keystrokeSpeed")
            SettingsNote(settings.keystrokeSpeed.detail)
            LabeledContent("Confirm before typing more than") {
                Stepper(value: $settings.keystrokeWarnThreshold, in: 200...20000, step: 200) {
                    Text("\(settings.keystrokeWarnThreshold) characters")
                        .monospacedDigit().frame(minWidth: 110, alignment: .trailing)
                }
            }
            .settingsRow("general.keystrokeWarn")
            SettingsNote("The \"Send as keystrokes\" action prompts before typing a clip this long.")
        }
    }
}

/// Per-app plain or rich text overrides. The editing copy re-reads storage after a pane reset or import.
struct PasteProfilesSection: View {
    private let settings = AppSettings.shared
    @State private var overrides = PasteProfiles.overrides

    var body: some View {
        Section("Paste behavior per app") {
            ForEach(overrides.keys.sorted(), id: \.self) { bundleID in
                LabeledContent(CaptureAppInfo.resolve(bundleID).name) {
                    Picker("Mode", selection: modeBinding(bundleID)) {
                        Text("Follow default").tag(PasteProfiles.Mode.automatic)
                        Text("Always plain text").tag(PasteProfiles.Mode.plainText)
                        Text("Always rich text").tag(PasteProfiles.Mode.rich)
                    }
                    .labelsHidden()
                }
            }
            AppPickerMenu(title: "Add app override", excluded: Set(overrides.keys)) { bundleID in
                PasteProfiles.setMode(.plainText, forBundleID: bundleID)
                overrides = PasteProfiles.overrides
            }
            SettingsNote("Terminals and code editors paste plain text by default. Overrides here win over that built-in list.")
        }
        .settingsRow("capture.pasteProfiles")
        .onChange(of: settings.storageRevision) { _, _ in
            let stored = PasteProfiles.overrides
            if overrides != stored { overrides = stored }
        }
    }

    private func modeBinding(_ bundleID: String) -> Binding<PasteProfiles.Mode> {
        Binding(get: { overrides[bundleID] ?? .automatic }, set: { mode in
            PasteProfiles.setMode(mode, forBundleID: bundleID)
            overrides = PasteProfiles.overrides
        })
    }
}

#Preview("Paste") { PasteSettingsPane().clippyDesignSystem().frame(width: 640, height: 720) }
