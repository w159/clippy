import AppKit
import SwiftUI

/// Owns the popup panel: creates it, positions it per the user's position
/// mode (caret, mouse, last position, screen center), shows and hides it.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let store: ClipStore
    let settings = AppSettings.shared
    var panel: PastePanel?

    var onPaste: ((Clip, Bool) -> Void)?
    /// Paste several clips. `combined == true` joins them into one paste;
    /// false pastes them sequentially.
    var onPasteMany: (([Clip], _ combined: Bool, _ asPlainText: Bool) -> Void)?
    /// Paste a file clip. move == true moves (Cmd+Option+V), false copies (Cmd+V).
    var onPasteFile: ((Clip, _ move: Bool) -> Void)?
    var onPrimary: ((Clip) -> Void)?
    var onSendKeystrokes: ((Clip) -> Void)?
    var onEdit: ((Clip) -> Void)?
    var onOpenSettings: (() -> Void)?

    /// The app that was frontmost when the panel last opened. Synthetic paste
    /// and keystroke events need that app's text field to be the first responder;
    /// re-activating it before sending restores focus the panel briefly took.
    private(set) var previousApp: NSRunningApplication?

    var isVisible: Bool { panel?.isVisible ?? false }

    let displayMemory = PanelDisplayMemory()
    private var screenObserver: NSObjectProtocol?
    private var focusObserver: NSObjectProtocol?
    /// PNL-07: observes other Clippy windows taking key status to drop the panel level.
    var keyObserver: NSObjectProtocol?
    /// True while the panel's content is the lock view rather than the clip list.
    var showsLockView = false
    /// The clip list's hosting view, built on the first show and reused by every later one. Building the
    /// SwiftUI tree per show was the bulk of the panel's open time.
    var clipListHosting: NSHostingView<PanelClipListRoot>?
    /// True once the lock-state observation is armed (it re-arms itself, so arm it once).
    private var lockObserverArmed = false
    private var panelInteractionGeneration = 0
    private var interactionMonitor: Any?

    init(store: ClipStore) {
        self.store = store
        super.init()
        // PNL-06: re-clamp and prune remembered origins when displays change.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.screenParametersChanged() } }
        observeOtherWindows()
        interactionMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            guard let self, self.isVisible, event.windowNumber == self.panel?.windowNumber else { return event }
            self.panelInteractionGeneration &+= 1
            return event
        }
        // PNL-04: a request to focus the search field while locked means "unlock".
        focusObserver = NotificationCenter.default.addObserver(
            forName: .clippyFocusPanelSearch, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.showsLockView else { return }
                AppLock.shared.unlock()
            }
        }
    }

    isolated deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        if let interactionMonitor { NSEvent.removeMonitor(interactionMonitor) }
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        panelInteractionGeneration &+= 1
        // Smart Suggestions: capture the frontmost app's context BEFORE the
        // panel takes key status or orders in. Runs off-main; screen text
        // stays in memory and is dropped in hide().
        captureSuggestionContext()

        // OCR-02: the warm-up policy decides whether Vision needs warming
        // (image clips visible, rate-limited); the panel only reports the open.
        OCRWarmupPolicy.shared.panelDidShow()
        // Remember who had focus before the panel grabs key status, so the send
        // paths can hand keyboard focus back to that app. Skip Clippy itself
        // (e.g. when the panel is re-shown while already frontmost).
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        let panel = ensurePanel()
        // Re-apply level/float each show in case the user changed the setting
        // since the panel was last created.
        applyFloatLevel(to: panel)
        // PNL-03: a saved or default size below the layout minimum is clamped up.
        let size = clampedPanelSize(in: panel)

        // The root view is reused across presentations (building it was most of the open time), so what a
        // fresh view used to reset is reset explicitly: the search text here (normally already cleared in
        // hide(), off the open path), the pane, cursor, scroll, overlays and focus by
        // `PanelPresentation.begin()`. While the app lock is engaged the clip list is replaced by a
        // LockView (SEC-06); it is swapped back as soon as the user authenticates.
        if !store.query.isEmpty { store.query = "" }
        let locked = AppLock.shared.panelWillShow()
        installContent(in: panel, locked: locked)
        if !lockObserverArmed {
            lockObserverArmed = true
            observeLockState()
        }
        if !locked { PanelPresentation.shared.begin() }
        panel.appearance = Theme.nsAppearance(settings)

        // PNL-05: place the panel immediately from the configured fast fallback.
        // Caret mode can refine this asynchronously only when the result is close
        // enough to avoid a visible jump and the user has not interacted.
        let initialMouse = NSEvent.mouseLocation
        let initialFrame = fastFrame(size: size)
        let interactionAtShow = panelInteractionGeneration
        panel.setFrame(initialFrame, display: false)
        panel.makeKeyAndOrderFront(nil)
        // The list's own reset focuses the search field, but it may run before the window is key. Ask again once
        // the window is key so every show (including the first one after unlock) lands in the search field.
        if !locked { requestSearchFocusWhenKey() }
        if settings.positionMode == .caret {
            // AX can block in another process. Let the panel appear now, then
            // query the app that had focus before Clippy's panel took focus.
            let targetProcessID = previousApp?.processIdentifier
            Task.detached(priority: .userInitiated) { [weak self, weak panel] in
                guard let caret = CaretLocator.caretScreenRect(applicationPID: targetProcessID) else { return }
                await MainActor.run { [weak self, weak panel] in
                    guard let self, let panel, panel.isVisible else { return }
                    let target = self.frame(anchoredTo: caret, size: panel.frame.size)
                    let currentMouse = NSEvent.mouseLocation
                    let unchanged = self.panelInteractionGeneration == interactionAtShow
                    guard Self.shouldApplyCaretPlacement(
                        initialFrame: initialFrame, caretFrame: target,
                        initialMouse: initialMouse, currentMouse: currentMouse,
                        interactionUnchanged: unchanged
                    ) else { return }
                    panel.setFrame(target, display: true, animate: false)
                }
            }
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        settings.lastPanelOrigin = panel.frame.origin
        if let screen = panel.screen ?? screenContaining(rect: panel.frame),
           let display = PanelDisplayMemory.displayID(of: screen) {
            displayMemory.save(origin: panel.frame.origin, for: display)
        }
        if settings.rememberPanelSize {
            settings.panelWidth = panel.frame.width
            settings.panelHeight = panel.frame.height
        }
        endSheets(on: panel)
        panel.orderOut(nil)
        // The hidden panel keeps its event monitors off; the next show starts them again.
        PanelPresentation.shared.end()
        // Privacy: drop screen-derived context when the panel closes.
        store.clearSuggestions()
        // Release paged-in history and drop any page still loading, so a hidden panel holds only the resident window.
        store.resetOlder()
        // Clear the search now that the panel is gone: the empty query republishes the resident clips
        // (O(clips) on the main thread), which must not sit in front of the next show's first frame.
        if !store.query.isEmpty { store.query = "" }
    }

    /// Takes down every sheet and alert before the panel goes away. A window ordered out with a sheet still
    /// attached leaves AppKit modal to something nobody can see: no input works and Quit is refused.
    private func endSheets(on panel: PastePanel) {
        OCRPresenter.shared.dismiss()
        for sheet in panel.sheets.reversed() {
            panel.endSheet(sheet, returnCode: .cancel)
            sheet.orderOut(nil)
        }
    }

    /// Kicks off an off-main Accessibility read of the frontmost app and feeds
    /// the result to the store. No-op (and clears state) when the feature is off.
    private func captureSuggestionContext() {
        guard settings.suggestionsEnabled else {
            store.clearSuggestions()
            return
        }
        let ignored = Set(settings.ignoredBundleIDs)
        let maxChars = settings.suggestionsUseWindowText ? 1500 : 0
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ctx = ContextReader.capture(ignoredBundleIDs: ignored, maxChars: maxChars)
            DispatchQueue.main.async { self?.store.refreshSuggestions(context: ctx) }
        }
    }

    /// Hand keyboard focus back to the app that was frontmost when the panel
    /// opened. The panel is a nonactivating key window; after it orders out the
    /// target window does not always reclaim first responder on its own, so
    /// synthetic key events would otherwise land nowhere and beep. Re-activating
    /// the app forces its text field back to first responder before we type.
    func restoreFocusToPreviousApp() {
        // Re-resolve the target each time: a long-lived panel may hold a stale
        // previousApp (captured only at show()), and a nonactivating panel does
        // not steal frontmost, so the live frontmost is still the app we want to
        // send into. Prefer it when it is a real, running, non-Clippy app.
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier,
           !front.isTerminated {
            previousApp = front
        }
        guard let previousApp,
              previousApp.bundleIdentifier != Bundle.main.bundleIdentifier,
              !previousApp.isTerminated else { return }
        // PNL-08: cooperative activation (macOS 14+). Yield to the target, then
        // activate it on our behalf; `.activateAllWindows` brings its windows
        // forward reliably.
        NSApp.yieldActivation(to: previousApp)
        _ = previousApp.activate(from: NSRunningApplication.current, options: [.activateAllWindows])
    }

    /// Debug aid for UI smoke tests: render the panel's content into a PNG.
    /// Works even when the panel lost key status, since it draws the view
    /// hierarchy directly instead of capturing the screen.
    func snapshotPanel(to url: URL) {
        guard let view = panel?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        ImageViewer.importEdits()
    }

    func windowDidResignKey(_ notification: Notification) {
        // hideOnClickAway opt-in: hide when focus moves to another app.
        // panelPinned suppresses all auto-hide triggers, including this one.
        // Default (hideOnClickAway=false) preserves the original persistent behavior.
        guard settings.hideOnClickAway, !settings.panelPinned else { return }
        // Decide on the next turn: while key is moving to one of Clippy's own windows there is no key
        // window yet, and a sheet opening on the panel is indistinguishable from a click in another app.
        DispatchQueue.main.async { [weak self] in self?.hideIfFocusLeftClippy() }
    }

    /// Opening a Clippy-owned window (Settings, editor) or a sheet, alert or file dialog from the panel takes
    /// key away from it. Only focus that really left Clippy hides the panel.
    private func hideIfFocusLeftClippy() {
        guard let panel, panel.attachedSheet == nil, NSApp.modalWindow == nil, NSApp.keyWindow == nil,
              settings.hideOnClickAway, !settings.panelPinned else { return }
        hide()
    }

    /// An open sheet must never stop the user from quitting Clippy.
    func windowWillBeginSheet(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.panel?.sheets.forEach { $0.preventsApplicationTerminationWhenModal = false }
        }
    }

}
