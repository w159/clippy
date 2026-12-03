import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// Splits the extra cost of the kept-alive Settings detail between the pane stack and the panes themselves.
/// The same pane switches run under several detail hosts, each in its own window and model:
/// - plain: only the selected pane, as v2.4.3 showed it
/// - stack: the real `SettingsPaneStack`
/// - old-stack: a copy of the previous ZStack-based stack (before `SettingsPaneDeck`)
/// - stack-quiet: the real stack minus `.disabled` and the `settingsPaneActive` / `settingsFlashRow` environment writes
/// - stack-bare: stack-quiet minus `.accessibilityHidden` (only opacity and hit testing flip)
/// - appkit-deck: one `NSHostingView` per pane in a plain `NSView`, switched with `isHidden` only
/// Same gate as the rest of the harness (`CLIPPY_UI_HARNESS=1`, from the class's setUp).
extension SettingsLatencyHarnessTests {
    func testLatencySettingsDetailVariants() throws {
        let panes = SettingsPaneSection.all.flatMap(\.panes)
        let timed: [SettingsPaneID] = [.integrations, .scripts, .about, .general]
        let variants: [(name: String, make: (SettingsShellModel) -> AnyView)] = [
            ("plain", { AnyView(VariantPlainDetail(model: $0).clippyDesignSystem()) }),
            ("stack", { AnyView(VariantRealStackDetail(model: $0).clippyDesignSystem()) }),
            ("old-stack", { AnyView(VariantOldStack(model: $0).clippyDesignSystem()) }),
            // Removes `.disabled`, `\.settingsPaneActive` and `\.settingsFlashRow` from the slot.
            ("stack-quiet", { AnyView(VariantQuietStack(model: $0, hidesFromAccessibility: true).clippyDesignSystem()) }),
            // Removes everything stack-quiet does plus `.accessibilityHidden`.
            ("stack-bare", { AnyView(VariantQuietStack(model: $0, hidesFromAccessibility: false).clippyDesignSystem()) }),
            // Removes the SwiftUI deck and slot modifiers entirely: AppKit hosting views toggled by `isHidden`.
            ("appkit-deck", { AnyView(VariantAppKitDeck(model: $0)) }),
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

/// Copy of `SettingsPaneDeck` (private in the product file): every subview at the origin, full size, never measured.
private struct VariantDeckLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// Copy of the current `SettingsPaneStack` (deck layout, non-retained overlay) whose slot writes only `\.settingsShell`.
private struct VariantQuietStack: View {
    let model: SettingsShellModel
    let hidesFromAccessibility: Bool
    @State private var visited = SettingsVisitedPanes()

    var body: some View {
        let selected = model.selection
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                VariantDeckLayout {
                    ForEach(visited.deck(selected: selected)) { pane in
                        VariantQuietSlot(pane: pane, model: model, isActive: pane == selected,
                                         hidesFromAccessibility: hidesFromAccessibility)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .zIndex(pane == selected ? 1 : 0)
                    }
                }
            }
            .overlay {
                if !selected.retainsView {
                    VariantQuietSlot(pane: selected, model: model, isActive: true,
                                     hidesFromAccessibility: hidesFromAccessibility)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .clipped()
        .onChange(of: selected, initial: true) { _, pane in _ = visited.visit(pane) }
        .task(id: selected) { }
        .navigationTitle(selected.title)
    }
}

/// Slot with no `.disabled` and no `settingsPaneActive` / `settingsFlashRow` writes; opacity and hit testing still flip.
/// Confound: `settingsPaneActive` stays at its default (true), so hidden panes also run their activation tasks.
private struct VariantQuietSlot: View {
    let pane: SettingsPaneID
    let model: SettingsShellModel
    let isActive: Bool
    let hidesFromAccessibility: Bool

    var body: some View {
        let content = ScrollViewReader { proxy in
            SettingsPaneRegistry.view(for: pane)
                .onChange(of: model.jumpToken) { _, _ in scrollToPendingJump(proxy) }
                .onChange(of: isActive) { _, now in if now { scrollToPendingJump(proxy) } }
        }
        .environment(\.settingsShell, model)
        .opacity(isActive ? 1 : 0)
        .allowsHitTesting(isActive)
        if hidesFromAccessibility {
            content.accessibilityHidden(!isActive)
        } else {
            content
        }
    }

    private func scrollToPendingJump(_ proxy: ScrollViewProxy) {
        guard isActive, let target = model.flashRow else { return }
        withAnimation(ClippyMotion.animation(.standard, reduce: false)) { proxy.scrollTo(target, anchor: .center) }
    }
}

/// Reads `model.selection` in `body` so the representable updates on every pane switch.
private struct VariantAppKitDeck: View {
    let model: SettingsShellModel

    var body: some View {
        VariantAppKitDeckRepresentable(model: model, selected: model.selection)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One `NSHostingView` per mounted pane inside a plain container; visibility is only `isHidden`.
@MainActor
private struct VariantAppKitDeckRepresentable: NSViewRepresentable {
    let model: SettingsShellModel
    let selected: SettingsPaneID

    @MainActor
    final class Coordinator {
        var visited = SettingsVisitedPanes()
        var children: [SettingsPaneID: NSHostingView<AnyView>] = [:]
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        sync(container, coordinator: context.coordinator)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        sync(container, coordinator: context.coordinator)
    }

    private func sync(_ container: NSView, coordinator: Coordinator) {
        _ = coordinator.visited.visit(selected)
        var wanted = coordinator.visited.deck(selected: selected)
        if !selected.retainsView { wanted.append(selected) }
        for (pane, child) in coordinator.children where !wanted.contains(pane) {
            child.removeFromSuperview()
            coordinator.children[pane] = nil
        }
        for pane in wanted {
            let child: NSHostingView<AnyView>
            if let existing = coordinator.children[pane] {
                child = existing
            } else {
                child = NSHostingView(rootView: AnyView(
                    SettingsPaneRegistry.view(for: pane).environment(\.settingsShell, model).clippyDesignSystem()))
                child.autoresizingMask = [.width, .height]
                child.frame = container.bounds
                container.addSubview(child)
                coordinator.children[pane] = child
            }
            child.isHidden = pane != selected
        }
    }
}
