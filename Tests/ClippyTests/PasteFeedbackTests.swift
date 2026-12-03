import AppKit
import XCTest

@testable import Clippy

private struct Boom: Error {}

/// Collects notes from `@Sendable` notification and toast callbacks.
private final class NoteBox: @unchecked Sendable {
    var notes: [PanelStatusNote] = []
}

/// Paste feedback: every paste outcome reaches the user, refusals are typed, and a
/// paste that cannot happen does not damage the clipboard.
final class PasteFeedbackTests: CaptureTestCase {

    // MARK: - Helpers

    private func makeService(_ db: ClipDatabase, _ pb: NSPasteboard, keystroke: Bool = true,
                             richContentLoader: ((Clip) throws -> Clip)? = nil) -> PasteService {
        PasteService(monitor: makeMonitor(db, pb), sendKeystroke: { _ in keystroke },
                     frontmostBundleID: { "com.example.target" }, richContentLoader: richContentLoader)
    }

    private func missingImageClip() -> Clip {
        var image = makeTextClip("")
        image.contentKind = .image
        image.mediaFilename = "0000-missing.png"
        return image
    }

    /// Records every note posted on `center`.
    private func observe(_ center: NotificationCenter) -> NoteBox {
        let box = NoteBox()
        let token = center.addObserver(forName: .clippyPasteResult, object: nil, queue: nil) { note in
            if let status = note.object as? PanelStatusNote { box.notes.append(status) }
        }
        addTeardownBlock { center.removeObserver(token) }
        return box
    }

    // MARK: - Item 1: paste results reach the banner

    func testConnectedServiceDeliversAFailedPasteToTheBanner() throws {
        let db = try makeTestDatabase(self)
        let service = makeService(db, makePasteboard())
        let center = NotificationCenter()
        let banner = observe(center)
        PanelStatusMessages.connect(service, panelVisible: { true }, center: center)

        XCTAssertEqual(service.paste(missingImageClip(), asPlainText: false), .failed(.mediaMissing))

        // Old code: nothing ever assigned onResult, so no message was posted.
        XCTAssertEqual(banner.notes.count, 1)
        XCTAssertEqual(banner.notes.first?.severity, .danger)
        XCTAssertTrue(banner.notes.first?.message.contains("image data") ?? false)
    }

    func testCopiedOnlyBecauseAccessibilityIsOffSaysSoAndHowToGrantIt() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        let service = makeService(db, pb, keystroke: false)
        let center = NotificationCenter()
        let banner = observe(center)
        PanelStatusMessages.connect(service, panelVisible: { true }, center: center)

        let done = expectation(description: "paste")
        service.paste(makeTextClip("hello"), asPlainText: true) { _ in done.fulfill() }
        wait(for: [done], timeout: 5)

        XCTAssertEqual(banner.notes.count, 1)
        let note = banner.notes[0]
        XCTAssertEqual(note.severity, .warning)
        XCTAssertTrue(note.needsAccessibility, "the banner offers a button to the privacy pane")
        XCTAssertTrue(note.message.contains("Accessibility"))
        XCTAssertTrue(note.message.contains("System Settings"))
        XCTAssertEqual(pb.string(forType: .string), "hello", "the clip is still on the clipboard")
    }

    func testCleanPasteIsSilentAndEveryFailureHasItsOwnWording() {
        XCTAssertNil(PanelStatusMessages.note(for: .pasted))
        let errors: [PasteError] = [.mediaMissing, .fileUnavailable, .pasteboardWriteFailed, .nothingToPaste, .targetChanged]
        let messages = Set(errors.compactMap { PanelStatusMessages.note(for: .failed($0))?.message })
        XCTAssertEqual(messages.count, errors.count)
        XCTAssertEqual(PanelStatusMessages.note(for: .failed(.nothingToPaste))?.severity, .danger)
    }

    func testHiddenPanelGetsAToastInsteadOfAnUnseenBanner() throws {
        let db = try makeTestDatabase(self)
        let service = makeService(db, makePasteboard())
        let center = NotificationCenter()
        let banner = observe(center)
        let toasts = NoteBox()
        PanelStatusMessages.connect(service, panelVisible: { false }, center: center, toast: { toasts.notes.append($0) })

        service.paste(missingImageClip(), asPlainText: false)

        XCTAssertEqual(toasts.notes.count, 1)
        XCTAssertTrue(banner.notes.isEmpty)
    }

    // MARK: - Item 2: Send as Keystrokes

    func testSendAsKeystrokesWithoutAccessibilityTouchesNothingAndTellsTheUser() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        let service = makeService(db, pb)
        write(pb, "what the user had copied")
        let notices = NoteBox()
        service.onNotice = { notices.notes.append($0) }
        var prepared = false

        let outcome = service.sendAsKeystrokes(
            makeTextClip("typed text"), using: KeystrokeService(isTrusted: { false }), prepare: { prepared = true })

        XCTAssertEqual(outcome, .accessibilityNotGranted)
        XCTAssertFalse(prepared, "the panel must stay open to show the banner")
        // Old code copied the clip first, overwriting the clipboard although nothing was typed.
        XCTAssertEqual(pb.string(forType: .string), "what the user had copied")
        XCTAssertEqual(notices.notes.count, 1)
        XCTAssertTrue(notices.notes[0].needsAccessibility)
        XCTAssertTrue(notices.notes[0].message.contains("Accessibility"))
    }

    func testPreflightChecksTrustAndText() {
        XCTAssertEqual(KeystrokeService(isTrusted: { true }).preflight("abc"), .ready)
        XCTAssertEqual(KeystrokeService(isTrusted: { true }).preflight(""), .nothingToType)
        XCTAssertEqual(KeystrokeService(isTrusted: { false }).preflight("abc"), .accessibilityNotGranted)
        XCTAssertNil(KeystrokePreflight.ready.note)
    }

    func testEscapeStopsTyping() {
        XCTAssertTrue(KeystrokeService.isStopKey(53))
        XCTAssertFalse(KeystrokeService.isStopKey(0))
        KeystrokeService(isTrusted: { true }).cancelTyping()
    }

    // MARK: - Item 3: degraded and failing writes

    func testRichContentReadFailurePastesPlainTextAndSaysSo() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        let service = makeService(db, pb, richContentLoader: { _ in throw Boom() })
        let notices = NoteBox()
        service.onNotice = { notices.notes.append($0) }

        let done = expectation(description: "paste")
        service.paste(makeTextClip("formatted"), asPlainText: false) { _ in done.fulfill() }
        wait(for: [done], timeout: 5)

        XCTAssertEqual(pb.string(forType: .string), "formatted")
        XCTAssertEqual(notices.notes.count, 1)
        XCTAssertTrue(notices.notes.first?.message.contains("without formatting") ?? false)
    }

    func testNoFormattingNoticeWhenPlainTextWasAskedFor() throws {
        let db = try makeTestDatabase(self)
        let service = makeService(db, makePasteboard(), richContentLoader: { _ in throw Boom() })
        let notices = NoteBox()
        service.onNotice = { notices.notes.append($0) }
        let done = expectation(description: "paste")
        service.paste(makeTextClip("plain"), asPlainText: true) { _ in done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(notices.notes.isEmpty)
    }

    func testUnwritableImageFailsBeforeTheClipboardIsCleared() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        let service = makeService(db, pb)
        write(pb, "what the user had copied")
        let name = "0001-empty.png"
        try Data().write(to: db.media.url(for: name))
        var image = makeTextClip("")
        image.contentKind = .image
        image.mediaFilename = name

        XCTAssertEqual(service.paste(image, asPlainText: false), .failed(.mediaMissing))
        // Old code cleared the pasteboard first and then wrote nothing.
        XCTAssertEqual(pb.string(forType: .string), "what the user had copied")
    }

    /// A pasteboard write that fails after clearing leaves the user's previous clipboard intact.
    /// Old code cleared first and wrote the PNG with a bare `setData`, with nothing to restore from.
    func testFailedImageWriteRestoresThePreviousClipboard() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        let service = PasteService(
            monitor: makeMonitor(db, pb), sendKeystroke: { _ in true },
            frontmostBundleID: { "com.example.target" },
            imageWriter: { board, _ in board.clearContents(); return false })
        let item = NSPasteboardItem()
        item.setString("what the user had copied", forType: .string)
        item.setString("<b>rich</b>", forType: .html)
        pb.clearContents()
        pb.writeObjects([item])
        let name = "0003-valid.png"
        try pngData().write(to: db.media.url(for: name))
        var image = makeTextClip("")
        image.contentKind = .image
        image.mediaFilename = name

        XCTAssertEqual(service.paste(image, asPlainText: false), .failed(.pasteboardWriteFailed))
        XCTAssertEqual(pb.string(forType: .string), "what the user had copied", "the failed write must not wipe the clipboard")
        XCTAssertEqual(pb.string(forType: .html), "<b>rich</b>", "every type of the old item comes back")
        XCTAssertNil(pb.data(forType: .png))
    }

    // MARK: - Item 4: injected media store

    func testStoredFileFallbackReadsTheInjectedMediaStore() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        let service = makeService(db, pb)
        let stored = "0002-\(UUID().uuidString).bin"
        try Data("payload".utf8).write(to: db.media.url(for: stored))
        var file = makeTextClip("stored-\(UUID().uuidString).txt")
        file.contentKind = .file
        file.filePath = nil
        file.mediaFilename = stored

        let done = expectation(description: "paste")
        // Old code looked in ClipDatabase.shared.media and answered .fileUnavailable.
        XCTAssertEqual(service.pasteFile(file, move: false) { _ in done.fulfill() }, .pasted)
        wait(for: [done], timeout: 5)
    }

    // MARK: - Item 5: typed merge and append results

    private func clip(_ text: String, id: Int64? = 1) -> Clip {
        var made = makeTextClip(text)
        made.id = id
        return made
    }

    func testMergeRefusalsAreTypedAndHaveMessages() {
        let secret: (Clip) -> Bool = { $0.contentText == "secret" }
        var saved: [String] = []
        let save: (String) throws -> Int64 = { saved.append($0); return 9 }

        XCTAssertEqual(ClipMergeActions.merge([clip("a")], separator: .newline, isSensitive: secret, save: save),
                       .refused(.fewerThanTwo))
        XCTAssertEqual(ClipMergeActions.merge([clip("a"), clip("secret")], separator: .newline, isSensitive: secret, save: save),
                       .refused(.sensitive))
        var image = clip("")
        image.contentKind = .image
        XCTAssertEqual(ClipMergeActions.merge([image, image], separator: .newline, isSensitive: secret, save: save),
                       .refused(.noText))
        XCTAssertTrue(saved.isEmpty)
        for refusal in [ClipMergeRefusal.fewerThanTwo, .sensitive, .noText] {
            XCTAssertEqual(ClipMergeOutcome.refused(refusal).note?.severity, .warning)
        }
    }

    func testMergeReportsLeftOutSensitiveClipsAndSaveFailure() {
        let secret: (Clip) -> Bool = { $0.contentText == "secret" }
        var saved: [String] = []
        let merged = ClipMergeActions.merge([clip("a"), clip("secret"), clip("b")], separator: .newline, isSensitive: secret) {
            saved.append($0)
            return 42
        }
        XCTAssertEqual(merged, .merged(clipID: 42, skippedSensitive: 1))
        XCTAssertEqual(saved, ["a\nb"])
        XCTAssertNotNil(merged.note, "dropping a sensitive clip is never silent")
        XCTAssertNil(ClipMergeOutcome.merged(clipID: 1, skippedSensitive: 0).note)

        let failed = ClipMergeActions.merge([clip("a"), clip("b")], separator: .newline) { _ in throw Boom() }
        XCTAssertEqual(failed, .failed)
        XCTAssertEqual(failed.note?.severity, .danger)
    }

    func testMergeSelectedPostsItsRefusalToThePanel() throws {
        let db = try makeTestDatabase(self)
        let center = NotificationCenter()
        let banner = observe(center)

        // Old code returned nil and showed nothing.
        let outcome = ClipMergeActions.mergeSelected([clip("only one")], database: db, center: center)

        XCTAssertEqual(outcome, .refused(.fewerThanTwo))
        XCTAssertEqual(banner.notes.count, 1)
        XCTAssertTrue(banner.notes[0].message.contains("two"))
    }

    func testMergeSelectedSavesTheMergedClip() throws {
        let db = try makeTestDatabase(self)
        let first = try db.insertTextClip("one")
        let second = try db.insertTextClip("two")
        let clips = try db.allClips().filter { $0.id == first || $0.id == second }
        let center = NotificationCenter()
        let banner = observe(center)

        let outcome = ClipMergeActions.mergeSelected(clips, separator: .newline, database: db, center: center)

        guard case .merged = outcome else { return XCTFail("expected a merge, got \(outcome)") }
        XCTAssertTrue(try db.allClips().contains { $0.contentText == "one\ntwo" || $0.contentText == "two\none" })
        XCTAssertTrue(banner.notes.isEmpty)
    }

    func testAppendRefusalsAreTyped() {
        var saved: [String] = []
        let save: (Int64, String) throws -> Void = { saved.append($1) }
        let secretText: (String) -> Bool = { $0 == "hunter2" }
        func append(_ text: String?, to target: Clip, sensitive: Bool = false) -> ClipAppendOutcome {
            ClipMergeActions.append(text, to: target, separator: .newline, isSensitive: { _ in sensitive },
                                    isSensitiveText: secretText, save: save)
        }
        var image = clip("")
        image.contentKind = .image

        XCTAssertEqual(append("x", to: clip("base"), sensitive: true), .refused(.sensitiveClip))
        XCTAssertEqual(append("x", to: image), .refused(.notTextClip))
        XCTAssertEqual(append("x", to: clip("base", id: nil)), .refused(.unsaved))
        XCTAssertEqual(append(nil, to: clip("base")), .refused(.clipboardNotText))
        XCTAssertEqual(append("hunter2", to: clip("base")), .refused(.sensitiveClipboard))
        XCTAssertEqual(append("  \n", to: clip("base")), .refused(.clipboardBlank))
        XCTAssertTrue(saved.isEmpty)
        let refusals: [ClipAppendRefusal] = [.sensitiveClip, .notTextClip, .unsaved, .clipboardNotText, .clipboardBlank, .sensitiveClipboard]
        XCTAssertEqual(Set(refusals.compactMap { ClipAppendOutcome.refused($0).note?.message }).count, refusals.count)
    }

    func testAppendSavesAndReportsADatabaseFailure() {
        var saved: [(Int64, String)] = []
        let ok = ClipMergeActions.append("more", to: clip("base", id: 5), separator: .newline) { saved.append(($0, $1)) }
        XCTAssertEqual(ok, .appended)
        XCTAssertEqual(saved.first?.0, 5)
        XCTAssertEqual(saved.first?.1, "base\nmore")
        XCTAssertNil(ok.note)

        let failed = ClipMergeActions.append("more", to: clip("base"), separator: .newline) { _, _ in throw Boom() }
        XCTAssertEqual(failed, .failed)
        XCTAssertEqual(failed.note?.severity, .danger)
    }

    func testAppendClipboardPostsItsRefusalToThePanel() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        let center = NotificationCenter()
        let banner = observe(center)

        // An empty clipboard: old code returned false and showed nothing.
        let outcome = ClipMergeActions.appendClipboard(to: clip("base"), database: db, pasteboard: pb, center: center)

        XCTAssertEqual(outcome, .refused(.clipboardNotText))
        XCTAssertEqual(banner.notes.count, 1)
        XCTAssertTrue(banner.notes[0].message.contains("clipboard"))
    }

    // MARK: - Item 6: paste stack keeps an undelivered item

    func testPasteStackKeepsTheItemUntilAPasteWasDelivered() {
        let stack = PasteStack(order: .fifo, isSensitive: { _ in false })
        let controller = PasteStackController(stack: stack, toast: { _, _ in })
        var result: PasteResult = .copiedOnly(.accessibilityNotGranted)
        controller.start(newestClip: { nil }, paste: { _, done in done(result) })
        controller.add(clip("queued", id: 7))

        controller.pasteNext()
        // Old code removed the item on any result but .failed, losing it though nothing was typed.
        XCTAssertEqual(stack.count, 1, "copy-only keeps the item")

        result = .copiedOnly(.targetNotActivated)
        controller.pasteNext()
        XCTAssertEqual(stack.count, 1)

        result = .failed(.pasteboardWriteFailed)
        controller.pasteNext()
        XCTAssertEqual(stack.count, 1)

        result = .pasted
        controller.pasteNext()
        XCTAssertEqual(stack.count, 0, "a delivered paste consumes the item")
        controller.stop()
    }

    // MARK: - Item 7: global paste hotkeys

    func testHotkeyLookupDistinguishesADatabaseErrorFromAnEmptyHistory() {
        let failed = RecentClipLookup.find(offset: 0, fetch: { _ in throw Boom() })
        guard case .failed = failed else { return XCTFail("a read error must not look like an empty history") }
        XCTAssertEqual(failed.note?.severity, .danger)
        XCTAssertTrue(failed.note?.message.contains("could not read") ?? false)

        let empty = RecentClipLookup.find(offset: 1, fetch: { _ in [self.clip("only")] })
        guard case .empty = empty else { return XCTFail("expected an empty lookup") }
        XCTAssertNotNil(empty.note)

        let found = RecentClipLookup.find(offset: 1, fetch: { _ in [self.clip("newest"), self.clip("previous")] })
        guard case .clip(let clip) = found else { return XCTFail("expected a clip") }
        XCTAssertEqual(clip.contentText, "previous")
        XCTAssertNil(found.note)
    }
}
