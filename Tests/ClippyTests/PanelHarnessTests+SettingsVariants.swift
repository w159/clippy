import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// Checks the real Settings detail host costs the same as a plain host that mounts only the selected pane.
/// The same pane switches run under each detail host, each in its own window and model:
/// - plain: only the selected pane, as v2.4.3 showed it
/// - stack: the real `SettingsPaneStack`
/// Same gate as the rest of the harness (`CLIPPY_UI_HARNESS=1`, from the class's setUp).
extension SettingsLatencyHarnessTests {
    func testLatencySettingsDetailVariants() throws {
        let panes = SettingsPaneSection.all.flatMap(\.panes)
        let timed: [SettingsPaneID] = [.integrations, .scripts, .about, .general]
        let variants: [(name: String, make: (SettingsShellModel) -> AnyView)] = [
            ("plain", { AnyView(VariantPlainDetail(model: $0).clippyDesignSystem()) }),
            ("stack", { AnyView(VariantRealStackDetail(model: $0).clippyDesignSystem()) }),
        ]

        for variant in variants {
            let model = SettingsShellModel(
                requestedSection: "",
                paneDefaults: UserDefaults(suiteName: "clippy.tests.\(UUID().uuidString)")!)
            model.selection = .general
            let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 715, height: 540),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: variant.make(model))
            window.makeKeyAndOrderFront(nil)
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            var settle = Date().addingTimeInterval(0.8)
            while Date() < settle { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

            // First visit to every pane.
            for pane in panes {
                let start = ContinuousClock.now
                model.selection = pane
                RunLoop.main.run(mode: .default, before: Date())
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                print("PERFMEASURE settings.variant.\(variant.name).first.\(pane.rawValue) \(String(format: "%.1f", Self.variantMilliseconds(since: start))) ms")
                fflush(stdout)
            }
            settle = Date().addingTimeInterval(0.5)
            while Date() < settle { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

            var samples: [SettingsPaneID: [Double]] = [:]
            for _ in 0..<8 {
                for pane in timed {
                    let start = ContinuousClock.now
                    model.selection = pane
                    RunLoop.main.run(mode: .default, before: Date())
                    window.contentView?.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    samples[pane, default: []].append(Self.variantMilliseconds(since: start))
                }
            }
            for pane in timed {
                let sorted = (samples[pane] ?? []).sorted()
                guard !sorted.isEmpty else { continue }
                print("PERFMEASURE settings.variant.\(variant.name).\(pane.rawValue).p50 \(String(format: "%.1f", sorted[sorted.count / 2])) ms")
                fflush(stdout)
            }
            XCTAssertEqual(model.selection, .general, "variant \(variant.name)")
            window.orderOut(nil)
        }
    }

    private static func variantMilliseconds(since start: ContinuousClock.Instant) -> Double {
        let parts = (ContinuousClock.now - start).components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }
}

/// v2.4.3 detail: only the selected pane exists. `SettingsShellModel` is `@Observable`, so reading
/// `model.selection` in `body` re-renders this view when the selection changes (as `SettingsView` does).
private struct VariantPlainDetail: View {
    let model: SettingsShellModel

    var body: some View {
        AnyView(SettingsPaneRegistry.view(for: model.selection))
            .environment(\.settingsShell, model)
    }
}

/// The real stack, as `SettingsView.detail` builds it (no focus work in `settle`).
private struct VariantRealStackDetail: View {
    let model: SettingsShellModel

    var body: some View {
        SettingsPaneStack(model: model, reduceMotion: false) { }
    }
}
