import CoreImage
import CoreImage.CIFilterBuiltins
import XCTest
@testable import Clippy

/// Smart actions (3.0): link cleaning, detection, calendar invites, QR codes, the cache and the URLs
/// the performer opens.
final class LinkCleanerTests: XCTestCase {
    func testRemovesCampaignAndClickParametersAndKeepsTheRest() {
        let link = "https://example.com/post?id=42&utm_source=news&utm_medium=email&fbclid=abc&lang=en"
        XCTAssertEqual(LinkCleaner.cleaned(link), "https://example.com/post?id=42&lang=en")
    }

    func testDropsTheQuestionMarkWhenEveryParameterWasTracking() {
        XCTAssertEqual(LinkCleaner.cleaned("https://example.com/a?utm_source=x&gclid=y"), "https://example.com/a")
    }

    func testKeepsTheFragmentAndPercentEncoding() {
        let link = "https://example.com/a%20b?q=caf%C3%A9&utm_campaign=z#section-2"
        XCTAssertEqual(LinkCleaner.cleaned(link), "https://example.com/a%20b?q=caf%C3%A9#section-2")
    }

    func testCleanLinksAndNonLinksReturnNil() {
        XCTAssertNil(LinkCleaner.cleaned("https://example.com/a?id=1"))
        XCTAssertNil(LinkCleaner.cleaned("https://example.com/"))
        XCTAssertNil(LinkCleaner.cleaned("not a link utm_source=x"))
        XCTAssertNil(LinkCleaner.cleaned("ftp://example.com/a?utm_source=x"))
        XCTAssertNil(LinkCleaner.cleaned("see https://example.com/?utm_source=x"), "text around a link is not one link")
        XCTAssertNil(LinkCleaner.cleaned(""))
        XCTAssertFalse(LinkCleaner.hasTracking("https://example.com/a?id=1"))
        XCTAssertTrue(LinkCleaner.hasTracking("  https://example.com/a?utm_source=x\n"))
    }

    func testSiteParametersOnlyApplyOnTheirSite() {
        XCTAssertEqual(LinkCleaner.cleaned("https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc"),
                       "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        XCTAssertEqual(LinkCleaner.cleaned("https://youtu.be/dQw4w9WgXcQ?si=abc"), "https://youtu.be/dQw4w9WgXcQ")
        XCTAssertEqual(LinkCleaner.cleaned("https://x.com/user/status/1?s=20&t=abc"), "https://x.com/user/status/1")
        // "si", "s" and "t" mean something elsewhere and are kept.
        XCTAssertNil(LinkCleaner.cleaned("https://example.com/search?s=shoes&t=2"))
        XCTAssertNil(LinkCleaner.cleaned("https://notyoutube.com/watch?si=abc"))
    }

    func testParameterNamesAreMatchedWithoutCase() {
        XCTAssertEqual(LinkCleaner.cleaned("https://example.com/?UTM_Source=x&FBCLID=y&a=1"), "https://example.com/?a=1")
    }

    func testRefIsKeptBecauseManySitesUseIt() {
        XCTAssertNil(LinkCleaner.cleaned("https://github.com/w159/clippy/tree/main?ref=feature"))
    }

    func testCleanAllRewritesEveryLinkInTextAndKeepsTheRest() {
        let text = "Read https://a.example/x?utm_source=n and https://b.example/y?id=2&fbclid=z today."
        XCTAssertEqual(LinkCleaner.cleanAll(in: text),
                       "Read https://a.example/x and https://b.example/y?id=2 today.")
        XCTAssertEqual(LinkCleaner.cleanAll(in: "no links here"), "no links here")
    }

    func testTheRemoveLinkTrackingTransformIsRegistered() throws {
        let transform = try XCTUnwrap(TransformRegistry.transform(id: "cleanup.linktracking"))
        XCTAssertEqual(try transform.apply("go https://e.example/?gclid=1"), "go https://e.example/")
    }
}

final class SmartActionDetectorTests: XCTestCase {
    /// A fixed "now" so date detection does not depend on the day the tests run.
    private let now: Date = {
        var parts = DateComponents()
        parts.year = 2027; parts.month = 1; parts.day = 1; parts.hour = 9
        return Calendar(identifier: .gregorian).date(from: parts) ?? Date()
    }()

    func testWebLinkOffersOpenAndCleanWhenTracked() throws {
        let actions = SmartActionDetector.actions(for: "https://example.com/p?id=1&utm_source=x", now: now)
        XCTAssertEqual(actions.count, 2)
        guard case .openLink(let url) = actions[0] else { return XCTFail("first action is \(actions[0])") }
        XCTAssertEqual(url.host, "example.com")
        guard case .copyCleanLink(_, let cleaned) = actions[1] else { return XCTFail("second action is \(actions[1])") }
        XCTAssertEqual(cleaned, "https://example.com/p?id=1")
        XCTAssertEqual(actions[0].title, "Open example.com")
    }

    func testUntrackedLinkOffersOnlyOpen() {
        let actions = SmartActionDetector.actions(for: "https://www.apple.com/mac/", now: now)
        XCTAssertEqual(actions.map(\.title), ["Open apple.com"])
    }

    func testEmailAddressOffersEmail() {
        let actions = SmartActionDetector.actions(for: "Write to support@example.com please", now: now)
        XCTAssertTrue(actions.contains(.email("support@example.com")), "\(actions)")
    }

    func testPhoneNumberOffersCall() {
        let actions = SmartActionDetector.actions(for: "Call (408) 996-1010 after lunch", now: now)
        XCTAssertTrue(actions.contains { if case .call = $0 { return true } else { return false } }, "\(actions)")
    }

    func testShortNumbersAreNotPhoneNumbers() {
        let actions = SmartActionDetector.actions(for: "Order 12345", now: now)
        XCTAssertFalse(actions.contains { if case .call = $0 { return true } else { return false } }, "\(actions)")
    }

    func testStreetAddressOffersMaps() {
        let actions = SmartActionDetector.actions(for: "1 Infinite Loop, Cupertino, CA 95014", now: now)
        XCTAssertTrue(actions.contains { if case .showInMaps = $0 { return true } else { return false } }, "\(actions)")
    }

    func testFutureDateWithATimeOffersATimedEvent() throws {
        let text = "Design review\nMarch 3, 2027 at 3:30 PM in the big room"
        let actions = SmartActionDetector.actions(for: text, now: now)
        let draft = try XCTUnwrap(actions.compactMap { action -> CalendarEventDraft? in
            if case .addToCalendar(let draft) = action { return draft } else { return nil }
        }.first, "\(actions)")
        XCTAssertFalse(draft.isAllDay)
        XCTAssertEqual(draft.title, "March 3, 2027 at 3:30 PM in the big room")
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: draft.start)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute], [2027, 3, 3, 15, 30])
        XCTAssertEqual(draft.resolvedEnd, draft.start.addingTimeInterval(3_600))
    }

    func testDateWithoutATimeIsAllDay() throws {
        let actions = SmartActionDetector.actions(for: "Launch on March 3, 2027", now: now)
        let draft = try XCTUnwrap(actions.compactMap { action -> CalendarEventDraft? in
            if case .addToCalendar(let draft) = action { return draft } else { return nil }
        }.first, "\(actions)")
        XCTAssertTrue(draft.isAllDay)
        XCTAssertEqual(draft.resolvedEnd, draft.start.addingTimeInterval(86_400))
    }

    func testPastDatesOfferNoCalendarAction() {
        let actions = SmartActionDetector.actions(for: "Shipped on March 3, 2020", now: now)
        XCTAssertFalse(actions.contains { if case .addToCalendar = $0 { return true } else { return false } })
    }

    func testMentionsTime() {
        XCTAssertTrue(SmartActionDetector.mentionsTime("3pm"))
        XCTAssertTrue(SmartActionDetector.mentionsTime("at 3 p.m."))
        XCTAssertTrue(SmartActionDetector.mentionsTime("15:30"))
        XCTAssertTrue(SmartActionDetector.mentionsTime("tomorrow at noon"))
        XCTAssertFalse(SmartActionDetector.mentionsTime("March 3, 2027"))
    }

    func testEventTitleIsTheDateLineOrEvent() {
        let text = "Team lunch Friday March 5, 2027\nbring snacks"
        let range = (text as NSString).range(of: "March 5, 2027")
        XCTAssertEqual(SmartActionDetector.eventTitle(for: range, in: text), "Team lunch Friday March 5, 2027")
        let bare = "March 5, 2027"
        XCTAssertEqual(SmartActionDetector.eventTitle(for: NSRange(location: 0, length: 13), in: bare), "Event")
        let long = String(repeating: "word ", count: 30) + "March 5, 2027"
        let longRange = (long as NSString).range(of: "March 5, 2027")
        XCTAssertEqual(SmartActionDetector.eventTitle(for: longRange, in: long).count, 80)
    }

    func testDuplicatesAreDroppedAndTheListIsCapped() {
        let repeated = Array(repeating: "https://example.com/same", count: 4).joined(separator: " ")
        XCTAssertEqual(SmartActionDetector.actions(for: repeated, now: now).count, 1)
        let many = (1...12).map { "https://site\($0).example/" }.joined(separator: "\n")
        XCTAssertEqual(SmartActionDetector.actions(for: many, now: now).count, SmartActionDetector.maxActions)
    }

    func testBlankAndPlainTextHaveNoActions() {
        XCTAssertTrue(SmartActionDetector.actions(for: "", now: now).isEmpty)
        XCTAssertTrue(SmartActionDetector.actions(for: "   \n", now: now).isEmpty)
        XCTAssertTrue(SmartActionDetector.actions(for: "just some words", now: now).isEmpty)
    }

    func testOnlyTheStartOfAHugeClipIsScanned() {
        let text = String(repeating: "x", count: SmartActionDetector.maxScannedCharacters + 10) + " https://late.example/"
        XCTAssertTrue(SmartActionDetector.actions(for: text, now: now).isEmpty)
    }

    func testMailtoLinkBecomesAnEmailAction() throws {
        let url = try XCTUnwrap(URL(string: "mailto:a%2Bb@example.com?subject=Hi"))
        XCTAssertEqual(SmartActionDetector.linkActions(url: url, matchedText: url.absoluteString), [.email("a+b@example.com")])
    }
}

final class CalendarInviteTests: XCTestCase {
    private func draft(allDay: Bool, title: String = "Design review") -> CalendarEventDraft {
        CalendarEventDraft(title: title, start: Date(timeIntervalSince1970: 1_804_000_000), end: nil,
                           isAllDay: allDay, sourceText: "March 3")
    }

    func testTimedEventUsesUTCStampsAndCRLF() {
        let ics = CalendarInvite.ics(for: draft(allDay: false), uid: "U1", stamp: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(ics.hasPrefix("BEGIN:VCALENDAR\r\nVERSION:2.0\r\n"))
        XCTAssertTrue(ics.hasSuffix("END:VEVENT\r\nEND:VCALENDAR\r\n"))
        XCTAssertTrue(ics.contains("UID:U1\r\n"))
        XCTAssertTrue(ics.contains("DTSTAMP:19700101T000000Z\r\n"))
        XCTAssertTrue(ics.contains("DTSTART:\(CalendarInvite.utcStamp(Date(timeIntervalSince1970: 1_804_000_000)))\r\n"))
        XCTAssertTrue(ics.contains("DTEND:\(CalendarInvite.utcStamp(Date(timeIntervalSince1970: 1_804_003_600)))\r\n"))
        XCTAssertTrue(ics.contains("SUMMARY:Design review\r\n"))
        XCTAssertFalse(ics.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "bare LF in the file")
    }

    func testAllDayEventUsesDateValues() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let ics = CalendarInvite.ics(for: draft(allDay: true), uid: "U2", stamp: Date(), timeZone: utc)
        XCTAssertTrue(ics.contains("DTSTART;VALUE=DATE:\(CalendarInvite.dateOnly(Date(timeIntervalSince1970: 1_804_000_000), timeZone: utc))\r\n"))
        XCTAssertTrue(ics.contains("DTEND;VALUE=DATE:\(CalendarInvite.dateOnly(Date(timeIntervalSince1970: 1_804_086_400), timeZone: utc))\r\n"))
    }

    func testTextIsEscaped() {
        XCTAssertEqual(CalendarInvite.escape("a,b;c\\d\ne"), "a\\,b\\;c\\\\d\\ne")
    }

    func testLongLinesFoldAt75Octets() {
        let line = "SUMMARY:" + String(repeating: "é", count: 60)
        let folded = CalendarInvite.fold(line)
        let pieces = folded.components(separatedBy: "\r\n")
        XCTAssertGreaterThan(pieces.count, 1)
        XCTAssertTrue(pieces.allSatisfy { $0.utf8.count <= 75 }, "\(pieces.map { $0.utf8.count })")
        XCTAssertTrue(pieces.dropFirst().allSatisfy { $0.hasPrefix(" ") })
        XCTAssertEqual(pieces.enumerated().map { $0.offset == 0 ? $0.element : String($0.element.dropFirst()) }.joined(), line)
    }

    func testWriteCreatesAReadableFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ics-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = try CalendarInvite.write(draft(allDay: false), directory: dir)
        XCTAssertEqual(url.pathExtension, "ics")
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("SUMMARY:Design review"))
    }
}

final class QRCodeReaderTests: XCTestCase {
    private func qrImage(_ text: String) throws -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        let output = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        return try XCTUnwrap(CIContext().createCGImage(output, from: output.extent))
    }

    func testReadsTheTextOfAQRCode() throws {
        XCTAssertEqual(QRCodeReader.payloads(in: try qrImage("https://example.com/menu?utm_source=qr")),
                       ["https://example.com/menu?utm_source=qr"])
    }

    func testWebPayloadOffersOpenCleanAndCopy() {
        let actions = QRCodeReader.actions(for: ["https://example.com/menu?utm_source=qr"])
        XCTAssertEqual(actions.map(\.title), ["Open example.com", "Copy Link Without Tracking", "Copy QR Code Text"])
    }

    func testPlainPayloadOffersCopy() {
        XCTAssertEqual(QRCodeReader.actions(for: ["WIFI:S:Home;T:WPA;P:secret;;"]).map(\.title), ["Copy QR Code Text"])
        XCTAssertTrue(QRCodeReader.actions(for: []).isEmpty)
    }

    func testAnImageWithoutACodeHasNoPayloads() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        XCTAssertTrue(QRCodeReader.payloads(in: try XCTUnwrap(context.makeImage())).isEmpty)
    }
}

final class SmartActionCacheTests: XCTestCase {
    private func clip(_ id: Int64, _ text: String) -> Clip {
        var clip = makeTextClip(text)
        clip.id = id
        return clip
    }

    func testStoresAndEvictsTheOldestEntry() {
        let cache = SmartActionCache(capacity: 2)
        let a = SmartActionCache.Key(clip: clip(1, "a")), b = SmartActionCache.Key(clip: clip(2, "b"))
        let c = SmartActionCache.Key(clip: clip(3, "c"))
        cache.store([.email("a@x.com")], for: a)
        cache.store([], for: b)
        XCTAssertEqual(cache.actions(for: a), [.email("a@x.com")])
        XCTAssertEqual(cache.actions(for: b), [])
        cache.store([.call("5551234567")], for: c)
        XCTAssertEqual(cache.count, 2)
        XCTAssertNil(cache.actions(for: a))
        XCTAssertNotNil(cache.actions(for: c))
    }

    func testEditedTextIsADifferentKey() {
        XCTAssertNotEqual(SmartActionCache.Key(clip: clip(1, "before")), SmartActionCache.Key(clip: clip(1, "after")))
    }

    func testSensitiveAndFileClipsHaveNoActions() {
        let link = clip(1, "https://example.com/")
        XCTAssertFalse(SmartActionCache.detect(clip: link, imageURL: nil, sensitive: false).isEmpty)
        XCTAssertTrue(SmartActionCache.detect(clip: link, imageURL: nil, sensitive: true).isEmpty)
        var file = link
        file.contentKind = .file
        XCTAssertTrue(SmartActionCache.detect(clip: file, imageURL: nil, sensitive: false).isEmpty)
        var image = link
        image.contentKind = .image
        XCTAssertTrue(SmartActionCache.detect(clip: image, imageURL: nil, sensitive: false).isEmpty)
    }
}

final class SmartActionPerformerURLTests: XCTestCase {
    func testEmailCallAndMapsURLs() throws {
        XCTAssertEqual(SmartActionPerformer.url(for: .email("a+b@example.com"))?.absoluteString, "mailto:a+b@example.com")
        XCTAssertEqual(SmartActionPerformer.url(for: .call("+1 (408) 996-1010"))?.absoluteString, "tel:+14089961010")
        let maps = try XCTUnwrap(SmartActionPerformer.url(for: .showInMaps("1 Infinite Loop\nCupertino, CA")))
        XCTAssertEqual(maps.scheme, "maps")
        let query = URLComponents(url: maps, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
        XCTAssertEqual(query, "1 Infinite Loop, Cupertino, CA")
    }

    func testOpenLinkPassesTheURLThroughAndCopyActionsHaveNone() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))
        XCTAssertEqual(SmartActionPerformer.url(for: .openLink(url)), url)
        XCTAssertNil(SmartActionPerformer.url(for: .copyCodeText("x")))
        XCTAssertNil(SmartActionPerformer.url(for: .copyCleanLink(original: "a", cleaned: "b")))
    }

    @MainActor
    func testCopyActionsCopyAndReportCopied() {
        var copied: [String] = []
        let outcome = SmartActionPerformer.perform(.copyCleanLink(original: "a", cleaned: "b"),
                                                   copy: { copied.append($0) }, open: { _ in true })
        XCTAssertEqual(copied, ["b"])
        XCTAssertEqual(outcome, .copied)
    }

    @MainActor
    func testOpenFailureIsReported() throws {
        let outcome = SmartActionPerformer.perform(.openLink(try XCTUnwrap(URL(string: "https://e.example"))),
                                                   copy: { _ in }, open: { _ in false })
        guard case .failed = outcome else { return XCTFail("\(outcome)") }
    }
}
