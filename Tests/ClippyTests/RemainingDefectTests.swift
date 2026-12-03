import XCTest

@testable import Clippy

/// Wave 4 feature defects: rename focus, the move label, editor drafts, merge notices, pasteSequence.
@MainActor
final class RemainingDefectTests: CaptureTestCase {

    // MARK: Rename focus (all three entry points share one function)

    /// Old code had no `whenRenameBegins`; the menu and card paths never released focus.
    func testRenameBeginReleasesPanelFocus() {
        XCTAssertNil(PanelFocusPolicy.whenRenameBegins())
    }

    // MARK: Move Here label

    /// Old label "Move Here and Remove Original" promised a move in every app.
    func testMoveHereTitleDoesNotPromiseAMoveEverywhere() {
        XCTAssertFalse(ClipContextMenuModel.moveHereTitle.contains("Remove Original"))
        XCTAssertTrue(ClipContextMenuModel.moveHereTitle.contains("Finder"))
    }

    func testMoveOutsideFinderTellsTheUserItWasACopy() throws {
        let db = try makeTestDatabase(self)
        let monitor = makeMonitor(db, makePasteboard())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("move-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        var clip = makeTextClip("f.txt")
        clip.contentKind = .file
        clip.filePath = file.path

        func notes(front: String) -> [PanelStatusNote] {
            let service = PasteService(monitor: monitor, sendKeystroke: { _ in true }, frontmostBundleID: { front })
            var seen: [PanelStatusNote] = []
            service.onNotice = { seen.append($0) }
            let done = expectation(description: front)
            service.pasteFile(clip, move: true) { _ in done.fulfill() }
            wait(for: [done], timeout: 5)
            return seen
        }
        XCTAssertTrue(notes(front: PasteService.finderBundleID).isEmpty)
        XCTAssertEqual(notes(front: "com.example.notfinder").count, 1, "old code pasted a copy silently")
    }

    // MARK: Editor drafts keep formatting-only edits

    /// Old `currentDraft` required changed text or title, so a formatting-only edit returned nil.
    func testFormattingOnlyEditProducesADraftWithItsRTF() {
        let rtf = Data("{\\rtf1 hi}".utf8)
        let draft = EditorDraft.unsaved(clipID: 1, text: "same", title: "", baseText: "same", baseTitle: "", rtf: rtf)
        XCTAssertEqual(draft?.rtf, rtf)
        XCTAssertNil(EditorDraft.unsaved(clipID: 1, text: "same", title: "", baseText: "same", baseTitle: "", rtf: nil))
        XCTAssertNil(EditorDraft.unsaved(clipID: nil, text: "a", title: "", baseText: "b", baseTitle: "", rtf: rtf))
    }

    func testDraftRTFSurvivesEncodingAndOldDraftsStillDecode() throws {
        let rtf = Data([1, 2, 3])
        let draft = EditorDraft(clipID: 4, text: "t", title: "", baseText: "b",
                                savedAt: Date(timeIntervalSince1970: 1_700_000_000), rtf: rtf)
        let data = try JSONEncoder().encode(draft)
        XCTAssertEqual(try JSONDecoder().decode(EditorDraft.self, from: data), draft)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["rtf"] = nil
        let old = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(try JSONDecoder().decode(EditorDraft.self, from: old).rtf)
    }

    // MARK: Paste N as One reports skipped clips

    func testSkippedCountAndNoteCoverImagesAndBlanks() {
        var image = makeTextClip("")
        image.contentKind = .image
        let clips = [makeTextClip("a"), image, makeTextClip("   "), makeTextClip("b")]
        XCTAssertEqual(ClipMerge.skippedCount(clips), 2)
        XCTAssertEqual(ClipMerge.mergedText(clips), "a\nb")
        XCTAssertNil(ClipMerge.skippedNote(0))
        XCTAssertEqual(ClipMerge.skippedNote(1)?.message, "1 non-text or blank clip was left out.")
        XCTAssertEqual(ClipMerge.skippedNote(2)?.severity, .warning)
    }

    /// Old `pasteCombined` never called `onNotice`, so the dropped image was silent.
    func testPasteCombinedTellsTheUserHowManyClipsWereSkipped() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        let service = PasteService(monitor: makeMonitor(db, pb), sendKeystroke: { _ in true },
                                   frontmostBundleID: { "com.example.target" })
        var notes: [PanelStatusNote] = []
        service.onNotice = { notes.append($0) }
        var image = makeTextClip("")
        image.contentKind = .image
        let done = expectation(description: "combined")
        service.pasteCombined([makeTextClip("a"), image, makeTextClip("b")], asPlainText: true) { _ in done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(pb.string(forType: .string), "a\nb")
        XCTAssertEqual(notes.map(\.message), ["1 non-text or blank clip was left out."])

        notes.removeAll()
        let clean = expectation(description: "clean")
        service.pasteCombined([makeTextClip("a"), makeTextClip("b")], asPlainText: true) { _ in clean.fulfill() }
        wait(for: [clean], timeout: 5)
        XCTAssertTrue(notes.isEmpty)
    }

    // MARK: PasteService.pasteSequence

    private func makeSequenceService(
        _ pb: NSPasteboard, _ db: ClipDatabase, front: @escaping () -> String,
        onKeystroke: @escaping (String?) -> Void
    ) -> PasteService {
        PasteService(monitor: makeMonitor(db, pb),
                     sendKeystroke: { _ in onKeystroke(pb.string(forType: .string)); return true },
                     frontmostBundleID: front, activationCenter: NotificationCenter(), activationTimeout: 0.2,
                     ownBundleID: "com.example.clippy")
    }

    func testSequencePastesEveryClipInOrderThenReportsPasted() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        var pasted: [String?] = []
        let service = makeSequenceService(pb, db, front: { "com.example.target" }) { pasted.append($0) }
        var results: [PasteResult] = []
        service.onResult = { results.append($0) }
        let done = expectation(description: "sequence")
        service.pasteSequence([makeTextClip("a"), makeTextClip("b"), makeTextClip("c")], asPlainText: true) { _ in
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(pasted, ["a", "b", "c"])
        XCTAssertEqual(results, [.pasted], "one final result, not one per clip")
    }

    func testEmptySequenceFailsWithNothingToPasteAndSendsNothing() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        write(pb, "kept")
        var keystrokes = 0
        let service = makeSequenceService(pb, db, front: { "com.example.target" }) { _ in keystrokes += 1 }
        var outcome: PasteResult?
        service.pasteSequence([], asPlainText: true) { outcome = $0 }
        XCTAssertEqual(outcome, .failed(.nothingToPaste), "completion is called synchronously")
        XCTAssertEqual(keystrokes, 0)
        XCTAssertEqual(pb.string(forType: .string), "kept")
    }

    func testSequenceStopsAtAClipThatCannotBeWrittenAndReportsWhy() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        var pasted: [String?] = []
        let service = makeSequenceService(pb, db, front: { "com.example.target" }) { pasted.append($0) }
        var missing = makeTextClip("")
        missing.contentKind = .image
        missing.mediaFilename = "0000-missing.png"
        let done = expectation(description: "sequence")
        var outcome: PasteResult?
        service.pasteSequence([makeTextClip("a"), missing, makeTextClip("c")], asPlainText: true) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(outcome, .failed(.mediaMissing))
        XCTAssertEqual(pasted, ["a"], "nothing after the failing clip is pasted")
    }

    func testSequenceStopsWhenTheActiveAppChangesMidway() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        var front = "com.example.target"
        var pasted: [String?] = []
        let service = makeSequenceService(pb, db, front: { front }) { pasted.append($0); front = "com.example.other" }
        let done = expectation(description: "sequence")
        var outcome: PasteResult?
        service.pasteSequence([makeTextClip("a"), makeTextClip("b")], asPlainText: true) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(outcome, .failed(.targetChanged))
        XCTAssertEqual(pasted, ["a"])
    }

    /// Old code reported `.copiedOnly` ("on the clipboard") for a first clip it never wrote.
    func testSequenceThatNeverActivatesTheTargetLeavesTheFirstClipOnTheClipboard() throws {
        let db = try makeTestDatabase(self)
        let pb = makePasteboard()
        write(pb, "before")
        var keystrokes = 0
        let monitor = makeMonitor(db, pb)
        monitor.sourceTracker.record(bundleID: "com.example.editor", name: "Editor", at: Date())
        let service = PasteService(monitor: monitor, sendKeystroke: { _ in keystrokes += 1; return true },
                                   frontmostBundleID: { "com.example.clippy" }, activationCenter: NotificationCenter(),
                                   activationTimeout: 0.2, ownBundleID: "com.example.clippy")
        let done = expectation(description: "sequence")
        var outcome: PasteResult?
        service.pasteSequence([makeTextClip("first"), makeTextClip("second")], asPlainText: true) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(outcome, .copiedOnly(.targetNotActivated))
        XCTAssertEqual(keystrokes, 0)
        XCTAssertEqual(pb.string(forType: .string), "first")
    }
}
