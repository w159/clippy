import AppKit
import Darwin
import Sparkle
import SwiftUI

extension AppDelegate {
    /// Wires the panel action callbacks. Factored out so the recovery Retry
    /// path can invoke it after a late database open without duplicating the
    /// large callback block from applicationDidFinishLaunching.
    func wirePanelCallbacks() {
        // Without this nothing received a paste outcome: failures and copy-only results were dropped.
        PanelStatusMessages.connect(pasteService, panelVisible: { [weak self] in self?.panelController.isVisible ?? false })
        panelController.onPaste = { [weak self] clip, asPlainText in
            guard let self else { return }
            let settings = AppSettings.shared
            if settings.hideAfterPaste && !settings.panelPinned { self.panelController.hide() }
            self.panelController.restoreFocusToPreviousApp()
            self.pasteService.paste(clip, asPlainText: asPlainText)
        }
        panelController.onPasteMany = { [weak self] clips, combined, asPlainText in
            guard let self else { return }
            let settings = AppSettings.shared
            if settings.hideAfterPaste && !settings.panelPinned { self.panelController.hide() }
            self.panelController.restoreFocusToPreviousApp()
            if combined {
                self.pasteService.pasteCombined(clips, asPlainText: asPlainText)
            } else {
                self.pasteService.pasteSequence(clips, asPlainText: asPlainText)
            }
        }
        panelController.onPasteFile = { [weak self] clip, move in
            guard let self else { return }
            let settings = AppSettings.shared
            if settings.hideAfterPaste && !settings.panelPinned { self.panelController.hide() }
            self.panelController.restoreFocusToPreviousApp()
            self.pasteService.pasteFile(clip, move: move)
        }
        panelController.onPrimary = { [weak self] clip in
            guard let self else { return }
            let settings = AppSettings.shared
            if settings.hideAfterPaste && !settings.panelPinned { self.panelController.hide() }
            if settings.clickCopyOnly {
                self.pasteService.copy(clip, asPlainText: settings.pastePlainTextByDefault)
            } else {
                self.panelController.restoreFocusToPreviousApp()
                self.pasteService.paste(clip, asPlainText: settings.pastePlainTextByDefault)
            }
        }
        panelController.onSendKeystrokes = { [weak self] clip in
            guard let self else { return }
            let settings = AppSettings.shared
            // Accessibility is checked first: without it nothing is typed, so the panel stays open to
            // show why and the clipboard is not overwritten.
            self.pasteService.sendAsKeystrokes(clip, using: self.keystrokeService) {
                if settings.hideAfterPaste && !settings.panelPinned { self.panelController.hide() }
                self.panelController.restoreFocusToPreviousApp()
            }
        }
        panelController.onEdit = { [weak self] clip in
            guard let self else { return }
            self.editorController.open(clip: clip, store: self.store)
        }
        panelController.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
    }

    // MARK: - Actions

    @objc func openPanel() {
        openPanelPerforming(nil)
    }

    /// Opens the panel, then hands it `action` (a `clippy://` link's arguments).
    func openPanelPerforming(_ action: PanelLaunchAction?) {
        // Re-opening a visible panel must not rebuild it (that resets the
        // query, selection, and scroll): ask it to focus its search field.
        switch PanelOpenPolicy.step(isVisible: panelController.isVisible, isKey: panelController.panel?.isKeyWindow ?? false) {
        case .show:
            panelController.show()
        case .focusSearch:
            NotificationCenter.default.post(name: .clippyFocusPanelSearch, object: nil)
        case .makeKeyAndFocusSearch:
            // A visible panel that is not key ignored the focus request: its
            // field cannot take focus until the window is key.
            panelController.panel?.makeKeyAndOrderFront(nil)
            NotificationCenter.default.post(name: .clippyFocusPanelSearch, object: nil)
        }
        if let action { PanelLaunchRequest.shared.post(action) }
    }

    @objc func openSettings() {
        // The panel floats above normal windows; hide it so Settings is not
        // opened behind it (PNL-07).
        panelController.hide()
        if settingsWindow == nil {
            let model = SettingsShellModel()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 715, height: 540),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            Self.configureSettingsWindow(window, model: model)
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            settingsWindow = window
        }
        // NSApp.activate(ignoringOtherApps:) is deprecated (macOS 27.0); use activate().
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// HIG settings: dim the minimize and zoom buttons and keep the title equal to
    /// the visible pane. Also strips `.miniaturizable` in case the caller left it in.
    static func configureSettingsWindow(_ window: NSWindow, model: SettingsShellModel) {
        window.styleMask.remove(.miniaturizable)
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.isReleasedWhenClosed = false
        window.title = model.selection.title
        model.onSelectionChange = { [weak window] pane in window?.title = pane.title }
    }

    @objc func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "All unpinned clips will be deleted. Pinned clips are kept."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        // NSApp.activate(ignoringOtherApps:) is deprecated (macOS 27.0); use activate().
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            do {
                try database.deleteUnclassifiedClips()
                // Bulk delete bypasses the per-clip hook, so drop the Spotlight donations too.
                ClipSpotlightIndexer.removeAll()
            } catch {
                ClippyLog.error("Clear history failed: \(error)", category: ClippyLog.storage)
            }
        }
    }

    // MARK: - Hotkeys

    /// Binds the named global hotkeys to their actions and registers stored chords.
    func configureHotKeys() {
        let center = HotKeyCenter.shared
        center.handlers[.showPanel] = { [weak self] in self?.panelController.toggle() }
        center.handlers[.pastePlain] = { [weak self] in
            self?.pasteRecent(offset: 0, asPlainText: true, route: .pastePlainHotkey)
        }
        center.handlers[.pastePrevious] = { [weak self] in self?.pasteRecent(offset: 1, asPlainText: false) }
        center.handlers[.pasteStackNext] = {
            NotificationCenter.default.post(name: .clippyPasteStackPasteNext, object: nil)
        }
        center.handlers[.pasteStackToggle] = {
            NotificationCenter.default.post(name: .clippyPasteStackToggle, object: nil)
        }
        center.registerAll()
        ClippyLog.info("Show Clippy shortcut is \(center.chords[.showPanel]?.spokenString ?? "off")" +
            (center.errors[.showPanel] == nil ? "" : " (not registered)"), category: ClippyLog.lifecycle)
    }

    /// Pastes the clip at `offset` (0 = newest) into the frontmost app.
    /// `route` selects the per-app paste-profile rule (the paste-plain hotkey is always plain).
    func pasteRecent(offset: Int, asPlainText: Bool, route: PasteRoute = .paste) {
        guard !(AppLock.shared.isEnabled && AppLock.shared.isLocked) else { return }
        // A database error used to look like an empty history (try?); the lookup says which it was.
        let lookup = RecentClipLookup.find(offset: offset, fetch: { try database.recentClips(limit: $0) })
        guard case .clip(let clip) = lookup else {
            if let note = lookup.note {
                PanelStatusMessages.deliver(note, panelVisible: panelController.isVisible)
            }
            return
        }
        let settings = AppSettings.shared
        if settings.hideAfterPaste && !settings.panelPinned { panelController.hide() }
        panelController.restoreFocusToPreviousApp()
        pasteService.paste(clip, asPlainText: asPlainText, route: route)
    }
}
