import AppKit
import SwiftUI

// The Capture settings pane (monitoring, images, files, sounds, ignored apps and types, text recognition).
// Launch capture and the type blocklist live in CaptureSettingsTab+Policy.swift.

struct CaptureSettingsTab: View {
    @Bindable private var settings = AppSettings.shared
    @Environment(\.clippyTokens) private var tokens
    @State private var soundVolumeSlider: Double = Double(AppSettings.shared.captureSoundVolume)
    @State private var notice: PaneNotice?

    /// The sound catalog grouped for the sectioned picker. Built once per process: the catalog is static, and
    /// grouping it per body filtered every option once per group.
    private static let soundSections: [SoundSection] = SoundSection.grouping(SoundCatalog.options)

    var body: some View {
        PaneScroll(title: "Capture", notice: $notice) {
            Section("Monitoring") {
                CaptureLaunchRow()
                LabeledContent("Polling interval: \(Int(settings.pollingIntervalMs)) ms") {
                    Slider(value: $settings.pollingIntervalMs, in: 100...1000, step: 50).accentTint()
                }
                .settingsRow("capture.polling")
                SettingsNote("Lower is more responsive; higher uses less idle CPU.")
                SettingsNote("Concealed items (password managers) and transient clipboard writes are always skipped.")
            }
            Section("Images and files") {
                Toggle("Capture copied images", isOn: $settings.captureImages).settingsManaged(AppSettings.Keys.captureImages)
                    .settingsRow("capture.images")
                sizePicker("Largest image to keep", selection: $settings.maxImageSizeMB, id: "capture.imageSize")
                SettingsNote("Bigger copies are ignored to keep the history database lean.")
                Toggle("Capture copied files", isOn: $settings.captureFiles).settingsManaged(AppSettings.Keys.captureFiles)
                    .settingsRow("capture.files")
                sizePicker("Store file contents up to", selection: $settings.maxFileSizeMB, id: "capture.fileSize")
                SettingsNote("Files at or below this size are kept locally so they can be pasted later even if the original moves. " +
                    "Larger files are stored as a location reference only. Avoid copying files with sensitive client data.")
            }
            CaptureLinksSection()
            soundsSection
            IgnoredAppsSection(bundleIDs: $settings.ignoredBundleIDs)
            CaptureTypeBlocklistSection()
            OCRSettingsSections(notice: $notice)
        }
        .onChange(of: settings.captureSoundVolume) { _, newValue in
            if Double(newValue) != soundVolumeSlider { soundVolumeSlider = Double(newValue) }
        }
    }

    /// Preset MB steps; a stored non-preset value stays selectable so it is never rewritten.
    private func sizePicker(_ title: String, selection: Binding<Int>, id: String) -> some View {
        // A non-positive stored value matches no option; show the nearest preset instead of an empty picker.
        let shown = Binding<Int>(
            get: { selection.wrappedValue > 0 ? selection.wrappedValue : FileSizePresets.nearest(toMB: selection.wrappedValue) },
            set: { selection.wrappedValue = $0 })
        return Picker(title, selection: shown) {
            ForEach(FileSizePresets.options(including: shown.wrappedValue), id: \.self) {
                Text(FileSizePresets.label(forMB: $0)).tag($0)
            }
        }
        .settingsRow(id)
    }

    private var soundsSection: some View {
        Section("Sounds") {
            Toggle("Play sound on capture", isOn: $settings.captureSoundEnabled).settingsRow("capture.sound")
            LabeledContent("Sound") {
                HStack(spacing: 8) {
                    Picker("Sound", selection: $settings.captureSoundID) {
                        ForEach(Self.soundSections) { section in
                            Section(section.group) {
                                ForEach(section.options) { Text($0.label).tag($0.id) }
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                    .onChange(of: settings.captureSoundID) { _, id in
                        SoundPlayer.play(id: id, volume: SoundPlayer.sliderToVolume(settings.captureSoundVolume))
                    }
                    IconButton("play.circle", label: "Preview selected sound") {
                        SoundPlayer.play(id: settings.captureSoundID, volume: SoundPlayer.sliderToVolume(settings.captureSoundVolume))
                    }
                }
            }
            .disabled(!settings.captureSoundEnabled)
            LabeledContent("Volume: \(Int(soundVolumeSlider))%") {
                Slider(value: $soundVolumeSlider, in: 0...100, step: 1, onEditingChanged: { editing in
                    guard !editing else { return }
                    settings.captureSoundVolume = Int(soundVolumeSlider)
                    SoundPlayer.play(id: settings.captureSoundID, volume: SoundPlayer.sliderToVolume(settings.captureSoundVolume))
                })
                .accentTint()
            }
            .disabled(!settings.captureSoundEnabled)
        }
    }
}

/// One group of the sound picker, in catalog order.
struct SoundSection: Identifiable, Sendable {
    let group: String
    let options: [SoundOption]
    var id: String { group }

    /// Groups `options` by `group`, keeping first-seen group order and each group's option order.
    static func grouping(_ options: [SoundOption]) -> [SoundSection] {
        var order: [String] = []
        var byGroup: [String: [SoundOption]] = [:]
        for option in options {
            if byGroup[option.group] == nil { order.append(option.group) }
            byGroup[option.group, default: []].append(option)
        }
        return order.map { SoundSection(group: $0, options: byGroup[$0] ?? []) }
    }
}

#Preview("Capture") { CaptureSettingsTab().clippyDesignSystem().frame(width: 640, height: 700) }
