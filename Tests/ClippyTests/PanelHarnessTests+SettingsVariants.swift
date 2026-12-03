import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// Splits the extra cost of the kept-alive Settings detail between the pane stack and the panes themselves.
/// The same pane switches run under three detail hosts, each in its own window and model:
/// - plain: only the selected pane, as v2.4.3 showed it
/// - stack: the real `SettingsPaneStack`
/// - old-stack: a copy of the previous ZStack-based stack (before `SettingsPaneDeck`)
/// Same gate as the rest of the harness (`CLIPPY_UI_HARNESS=1`, from the class's setUp).
extension SettingsLatencyHarnessTests {
    func testLatencySettingsDetailVariants() throws {
        let panes = SettingsPaneSection.all.flatMap(\.panes)
        let timed: [SettingsPaneID] = [.integrations, .scripts, .about, .general]
        let variants: [(name: String, make: (SettingsShellModel) -> AnyView)] = [
            ("plain", { AnyView(VariantPlainDetail(model: $0).clippyDesignSystem()) }),
            ("stack", { AnyView(VariantRealStackDetail(model: $0).clippyDesignSystem()) }),
            ("old-stack", { AnyView(VariantOldStack(model: $0).clippyDesignSystem()) }),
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

            // First visit to every pane (mounts them where the host keeps them).
            for pane in panes {
                let start = ContinuousClock.now
                model.selection = pane
                RunLoop.main.run(mode: .default, before: Date())
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                print("PERFMEASURE settings.variant.\(variant.name).first.\(pane.rawValue) \(String(format: "%.1f", Self.variantMilliseconds(since: start))) ms")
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

/// Copy of the pre-`SettingsPaneDeck` `SettingsPaneStack` (ZStack of every mounted pane) for the variant host.
private struct VariantOldStack: View {
    let model: SettingsShellModel
    @State private var visited = SettingsVisitedPanes()

    var body: some View {
        let selected = model.selection
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                ZStack {
                    ForEach(visited.mounted(selected: selected)) { pane in
                        VariantOldSlot(pane: pane, model: model, isActive: pane == selected, reduceMotion: false)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .zIndex(pane == selected ? 1 : 0)
                    }
                }
            }
            .clipped()
        .onChange(of: selected, initial: true) { _, pane in _ = visited.visit(pane) }
        .task(id: selected) { }
        .navigationTitle(selected.title)
    }
}

/// Copy of the pre-change `SettingsPaneSlot` (SettingsPaneRegistry.swift).
private struct VariantOldSlot: View {
    let pane: SettingsPaneID
    let model: SettingsShellModel
    let isActive: Bool
    let reduceMotion: Bool

    var body: some View {
        ScrollViewReader { proxy in
            SettingsPaneRegistry.view(for: pane)
                .onChange(of: model.jumpToken) { _, _ in scrollToPendingJump(proxy) }
                .onChange(of: isActive) { _, now in if now { scrollToPendingJump(proxy) } }
        }
        .environment(\.settingsShell, model)
        .environment(\.settingsFlashRow, isActive ? model.flashRow : nil)
        .environment(\.settingsPaneActive, isActive)
        .disabled(!isActive)
        .opacity(isActive ? 1 : 0)
        .allowsHitTesting(isActive)
        .accessibilityHidden(!isActive)
    }

    private func scrollToPendingJump(_ proxy: ScrollViewProxy) {
        guard isActive, let target = model.flashRow else { return }
        withAnimation(ClippyMotion.animation(.standard, reduce: reduceMotion)) { proxy.scrollTo(target, anchor: .center) }
    }
}
