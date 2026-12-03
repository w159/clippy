import AppKit
import SwiftUI

// MARK: - Content hosting

/// Root of the panel's clip list: the list with the design-system environment. A named type so the
/// controller can keep the hosting view (`NSHostingView<PanelClipListRoot>`) and reuse it.
struct PanelClipListRoot: View {
    let list: ClipListView

    var body: some View {
        list.clippyDesignSystem()
    }
}

extension PanelController {
    /// Builds the panel content: the lock view when `locked`, else the clip list. The clip list's hosting
    /// view is created once and reused for every later show; per-presentation state is reset by
    /// `PanelPresentation.begin()` instead of rebuilding the SwiftUI tree.
    func installContent(in panel: PastePanel, locked: Bool) {
        showsLockView = locked
        PanelPresentation.shared.lockShowing = locked
        if locked {
            let view = LockView(lock: AppLock.shared, onClose: { [weak self] in self?.hide() })
            panel.contentView = Self.clearHostingView(view.clippyDesignSystem())
            return
        }
        let hosting = clipListHosting ?? makeClipListHosting()
        clipListHosting = hosting
        if panel.contentView !== hosting {
            panel.contentView = hosting
        }
    }

    /// Creates the clip list hosting view (once per controller).
    func makeClipListHosting() -> NSHostingView<PanelClipListRoot> {
        let list = ClipListView(
            store: store,
            onPaste: { [weak self] clip, asPlainText in self?.onPaste?(clip, asPlainText) },
            onPasteMany: { [weak self] clips, combined, asPlainText in
                self?.onPasteMany?(clips, combined, asPlainText)
            },
            onPasteFile: { [weak self] clip, move in self?.onPasteFile?(clip, move) },
            onPrimary: { [weak self] clip in self?.onPrimary?(clip) },
            onSendKeystrokes: { [weak self] clip in self?.onSendKeystrokes?(clip) },
            onEdit: { [weak self] clip in self?.onEdit?(clip) },
            onClose: { [weak self] in self?.hide() },
            onOpenSettings: { [weak self] in
                // Settings opens alongside the panel; panel stays visible.
                self?.onOpenSettings?()
            }
        )
        return Self.clearHostingView(PanelClipListRoot(list: list))
    }

    /// Swaps the lock view for the clip list when the lock opens, and back to the
    /// lock view if it re-engages while the panel is visible.
    func observeLockState() {
        observeChanges(of: { AppLock.shared.isLocked }) { [weak self] locked in
            guard let self, let panel = self.panel, panel.isVisible,
                  locked != self.showsLockView else { return }
            self.installContent(in: panel, locked: locked)
            // The reused list was detached while the lock view showed: start it from a clean state.
            if !locked {
                PanelPresentation.shared.begin()
                self.requestSearchFocusWhenKey()
            }
        }
    }

    /// Asks the search field for focus on the next main-queue turn, after the window has become key.
    func requestSearchFocusWhenKey() {
        DispatchQueue.main.async { MainActor.assumeIsolated { PanelFocusRequest.shared.request() } }
    }

    /// Hosts SwiftUI content with a clear layer and no titlebar safe area, so the
    /// content's own GlassSurface is the window backdrop under the hidden titlebar.
    static func clearHostingView<Root: View>(_ root: Root) -> NSHostingView<Root> {
        let hosting = NSHostingView(rootView: root)
        hosting.safeAreaRegions = []
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        return hosting
    }
}
