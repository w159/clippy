import XCTest
@testable import Clippy

/// 3.0 capture controls: pausing capture, forgetting recent clips, the palette commands for both,
/// Universal Clipboard attribution and sharing.
@MainActor
final class CapturePauseTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makePause() -> (CapturePause, () -> [Bool]) {
        let pause = CapturePause(clock: { [unowned self] in self.now })
        var changes: [Bool] = []
        pause.onChange = { changes.append($0) }
        return (pause, { changes })
    }

    func testTimedPauseRecordsWhenItEndsAndResumesWhenDue() {
        let (pause, changes) = makePause()
        pause.pause(.fifteenMinutes)
        XCTAssertTrue(pause.isPaused)
        XCTAssertEqual(pause.resumeDate, now.addingTimeInterval(900))
        XCTAssertTrue(pause.statusText.hasPrefix("Paused until "), pause.statusText)

        now = now.addingTimeInterval(899)
        XCTAssertFalse(pause.resumeIfDue())
        XCTAssertTrue(pause.isPaused)

        now = now.addingTimeInterval(1)
        XCTAssertTrue(pause.resumeIfDue())
        XCTAssertFalse(pause.isPaused)
        XCTAssertNil(pause.resumeDate)
        XCTAssertEqual(changes(), [true, false])
    }

    func testPauseUntilResumedNeverEndsByItself() {
        let (pause, _) = makePause()
        pause.pause(.untilResumed)
        XCTAssertNil(pause.resumeDate)
        XCTAssertEqual(pause.statusText, "Capture paused")
        now = now.addingTimeInterval(365 * 86_400)
        XCTAssertFalse(pause.resumeIfDue())
        XCTAssertTrue(pause.isPaused)
    }

    func testToggleAndResumeOnlyReportRealChanges() {
        let (pause, changes) = makePause()
        pause.resume()
        XCTAssertEqual(changes(), [], "resume while capturing is not a change")
        pause.toggle()
        XCTAssertTrue(pause.isPaused)
        XCTAssertNil(pause.resumeDate)
        pause.toggle()
        XCTAssertFalse(pause.isPaused)
        XCTAssertEqual(pause.statusText, "Capturing")
        XCTAssertEqual(changes(), [true, false])
    }

    func testANewPauseReplacesTheOldOne() {
        let (pause, _) = makePause()
        pause.pause(.oneHour)
        pause.pause(.fiveMinutes)
        XCTAssertEqual(pause.resumeDate, now.addingTimeInterval(300))
    }

    func testTheTimerResumesCaptureByItself() async throws {
        let pause = CapturePause()
        let resumed = expectation(description: "resumed")
        pause.onChange = { if !$0 { resumed.fulfill() } }
        pause.pause(seconds: 0.2)
        XCTAssertTrue(pause.isPaused)
        await fulfillment(of: [resumed], timeout: 5)
        XCTAssertFalse(pause.isPaused)
    }

    func testLengthTitles() {
        XCTAssertEqual(CapturePause.Length.allCases.map(\.title),
                       ["For 5 Minutes", "For 15 Minutes", "For 1 Hour", "Until I Resume"])
    }
}

@MainActor
final class ForgetRecentClipsTests: XCTestCase {
    func testMessages() {
        XCTAssertEqual(ForgetRecentClips.message(count: 0, window: .oneHour).title, "Nothing to forget")
        XCTAssertEqual(ForgetRecentClips.message(count: 1, window: .fifteenMinutes).title,
                       "Forget 1 clip from the last 15 minutes?")
        let many = ForgetRecentClips.message(count: 3, window: .oneDay)
        XCTAssertEqual(many.title, "Forget 3 clips from the last 24 hours?")
        XCTAssertTrue(many.detail.contains("Pinned and filed clips are kept"))
    }

    func testCutoffs() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(ForgetWindow.fifteenMinutes.cutoff(now: now), now.addingTimeInterval(-900))
        XCTAssertEqual(ForgetWindow.oneHour.cutoff(now: now), now.addingTimeInterval(-3_600))
        XCTAssertEqual(ForgetWindow.oneDay.cutoff(now: now), now.addingTimeInterval(-86_400))
    }

    func testDeletesOnlyRecentUnfiledClipsAndFreesTheirMedia() throws {
        let db = try makeTestDatabase(self)
        let now = Date()
        var old = makeTextClip("old", createdAt: now.addingTimeInterval(-7_200))
        var recent = makeTextClip("recent", createdAt: now.addingTimeInterval(-60))
        var pinned = makeTextClip("pinned", createdAt: now.addingTimeInterval(-30))
        try db.saveCapturedClip(&old, cap: 100)
        try db.saveCapturedClip(&recent, cap: 100)
        try db.saveCapturedClip(&pinned, cap: 100)
        let category = try XCTUnwrap(try db.createCategory(named: "Keep", colorHex: "#007AFF", iconKind: .symbol,
                                                           iconValue: "tag").id)
        try db.setClip(try XCTUnwrap(pinned.id), inCategory: category, true)

        // A recent image clip whose files only it uses.
        for name in ["f.png", "f-thumb.png"] { try Data([0x1]).write(to: db.media.url(for: name)) }
        var image = makeImageClip(.init(mediaFilename: "f.png", thumbFilename: "f-thumb.png",
                                        pixelWidth: 1, pixelHeight: 1, byteSize: 1), createdAt: now.addingTimeInterval(-10))
        XCTAssertTrue(try db.saveCapturedImageClip(&image, cap: 100))

        let cutoff = ForgetWindow.fifteenMinutes.cutoff(now: now)
        XCTAssertEqual(try db.countUnfiledClips(since: cutoff), 2)
        let deleted = try db.deleteUnfiledClips(since: cutoff)
        XCTAssertEqual(Set(deleted), Set([try XCTUnwrap(recent.id), try XCTUnwrap(image.id)]))
        XCTAssertEqual(Set(try db.allClips().compactMap(\.id)), Set([try XCTUnwrap(old.id), try XCTUnwrap(pinned.id)]))
        for name in ["f.png", "f-thumb.png"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: db.media.url(for: name).path), name)
        }
        XCTAssertEqual(try db.countUnfiledClips(since: cutoff), 0)
        XCTAssertEqual(try db.deleteUnfiledClips(since: cutoff), [])
    }
}

@MainActor
final class CapturePaletteCommandsTests: XCTestCase {
    private func ids(paused: Bool, text: String?) -> [String] {
        CapturePaletteCommands.make(isPaused: paused, selectedText: text, pause: { _ in }, resume: {},
                                    forget: { _ in }, copy: { _ in }).map(\.id)
    }

    func testOffersPausesOrResumeAndAlwaysForget() {
        XCTAssertEqual(ids(paused: false, text: nil),
                       ["capture-pause-15", "capture-pause-60", "capture-pause-until", "forget-15", "forget-60", "forget-1440"])
        XCTAssertEqual(ids(paused: true, text: nil), ["capture-resume", "forget-15", "forget-60", "forget-1440"])
    }

    func testCleanLinkOnlyForATrackedLink() {
        XCTAssertTrue(ids(paused: false, text: "https://e.example/?utm_source=x").contains("copy-clean-link"))
        XCTAssertFalse(ids(paused: false, text: "https://e.example/").contains("copy-clean-link"))
        XCTAssertFalse(ids(paused: false, text: "hello").contains("copy-clean-link"))
    }

    func testEveryIdIsListed() {
        let all = Set(ids(paused: false, text: "https://e.example/?gclid=1") + ids(paused: true, text: nil))
        XCTAssertEqual(all, Set(CapturePaletteCommands.identifiers))
    }

    func testCommandsCallTheirHandlers() throws {
        var paused: [CapturePause.Length] = []
        var forgot: [ForgetWindow] = []
        var copied: [String] = []
        let commands = CapturePaletteCommands.make(
            isPaused: false, selectedText: "https://e.example/a?fbclid=1",
            pause: { paused.append($0) }, resume: {}, forget: { forgot.append($0) }, copy: { copied.append($0) })
        func run(_ id: String) throws { try XCTUnwrap(commands.first { $0.id == id }, id).perform() }
        try run("capture-pause-60")
        try run("forget-1440")
        try run("copy-clean-link")
        XCTAssertEqual(paused, [.oneHour])
        XCTAssertEqual(forgot, [.oneDay])
        XCTAssertEqual(copied, ["https://e.example/a"])
    }
}

final class UniversalClipboardSourceTests: XCTestCase {
    func testRemoteMarkerNamesUniversalClipboard() {
        let app = SourceAppTracker.universalClipboardSource(types: ["public.utf8-plain-text", "com.apple.is-remote-clipboard"])
        XCTAssertEqual(app, SourceAppTracker.App(bundleID: "com.apple.universal-clipboard", name: "Universal Clipboard"))
        XCTAssertNil(SourceAppTracker.universalClipboardSource(types: ["public.utf8-plain-text"]))
    }
}

final class ClipShareItemTests: XCTestCase {
    func testTextClipsShareTheirTextButNotBlankText() {
        XCTAssertEqual(ClipShareItem.make(clip: makeTextClip("hello"), mediaURL: nil), .text("hello"))
        XCTAssertNil(ClipShareItem.make(clip: makeTextClip("  \n"), mediaURL: nil))
    }

    func testImageAndFileClipsShareAnExistingFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString).png")
        try Data([0x1]).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        var image = makeTextClip("")
        image.contentKind = .image
        XCTAssertEqual(ClipShareItem.make(clip: image, mediaURL: file), .file(file))
        XCTAssertNil(ClipShareItem.make(clip: image, mediaURL: nil))
        var fileClip = makeTextClip("x")
        fileClip.contentKind = .file
        fileClip.filePath = file.path
        XCTAssertEqual(ClipShareItem.make(clip: fileClip, mediaURL: nil), .file(URL(fileURLWithPath: file.path)))
        fileClip.filePath = "/nonexistent/\(UUID().uuidString)"
        XCTAssertNil(ClipShareItem.make(clip: fileClip, mediaURL: nil))
    }
}
