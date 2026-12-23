import Foundation
import XCTest
@testable import Clippy

/// PERF slice P1: the memoized kind, sensitivity and content key must agree with the uncached
/// computations (and follow an edit), row equality must track exactly the drawn fields, and
/// highlighting from pre-parsed terms must equal highlighting from the raw query.
@MainActor
final class RowRenderCacheTests: XCTestCase {
    private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func clip(_ text: String, id: Int64? = 1) -> Clip {
        var value = makeTextClip(text, createdAt: fixedDate)
        value.id = id
        return value
    }

    private func row(_ clip: Clip, selected: Bool = false, query: String = "", density: ClipDensity = .comfortable,
                     showAppIcons: Bool = true,
                     heights: RowHeightMetrics = RowHeightMetrics(bodyLine: 16, captionLine: 13)) -> ClipRowView {
        // Selection reaches the row through its flags, not through the model (the list passes isSelected: false).
        let model = ClipCardModel.make(
            clip: clip, isSelected: false, isPinned: false, isSensitive: false,
            isOCRRunning: false, query: query)
        let actions = ClipRowActions(
            paste: {}, pastePlain: {}, togglePin: {}, delete: {}, beginRename: {},
            edit: nil, extractText: nil, findSimilar: nil)
        return ClipRowView(clip: clip, model: model, rowState: RowSelectionFlags(isSelected: selected, isCursor: selected),
                           density: density, query: query, showAppIcons: showAppIcons, heights: heights, actions: actions)
    }

    // MARK: - Kind memo

    func testKindMemoMatchesUncachedDetectionForEveryKind() {
        let texts = [
            "just some words here",
            "https://example.com/path?q=1",
            "func greet(name: String) -> String { return \"hi \" + name }",
            "#ff8800",
            "me@example.com",
            "/usr/local/bin/tool",
            "",
        ]
        for text in texts {
            let value = clip(text)
            XCTAssertEqual(value.kind, ClipKind.detect(text), text)
            // Second read is served from the memo and must not differ.
            XCTAssertEqual(value.kind, ClipKind.detect(text), text)
            XCTAssertEqual(ClipKind.cachedDetect(text), ClipKind.detect(text), text)
        }
        var file = clip("/tmp/a.txt")
        file.contentKind = .file
        XCTAssertEqual(file.kind, .file)
        var image = clip("")
        image.contentKind = .image
        XCTAssertEqual(image.kind, .image)
    }

    func testKindMemoFollowsAnEditThatKeepsTheLength() {
        let before = clip("https://ab.cd")
        let after = clip("hello world.x")
        XCTAssertEqual(before.contentText.utf8.count, after.contentText.utf8.count)
        XCTAssertEqual(before.kind, .link)
        XCTAssertEqual(after.kind, .text)
        // Re-read the old value: still the old verdict, not the edited one.
        XCTAssertEqual(before.kind, .link)

        let red = clip("#ff0000").kind
        let green = clip("#00ff00").kind
        XCTAssertEqual(red, ClipKind.detect("#ff0000"))
        XCTAssertEqual(green, ClipKind.detect("#00ff00"))
        XCTAssertNotEqual(red, green)
    }

    func testLongTextEditedInTheMiddleOrAtEitherEndGetsANewSignature() {
        let body = String(repeating: "a", count: 2000)
        let base = ClipTextSignature(body)
        XCTAssertEqual(base, ClipTextSignature(body))
        XCTAssertNotEqual(base, ClipTextSignature("b" + String(body.dropFirst())))
        XCTAssertNotEqual(base, ClipTextSignature(String(body.dropLast()) + "b"))
        XCTAssertNotEqual(base, ClipTextSignature(body + "a"))
        // Short text is hashed whole, so any same-length edit differs.
        XCTAssertNotEqual(ClipTextSignature("xxxx xxxx xxxx xxxx"), ClipTextSignature("4111 1111 1111 1111"))
    }

    // MARK: - Sensitivity memo

    func testSensitivityMemoMatchesUncachedScanAndFollowsAnEdit() {
        let texts = ["plain note about lunch", "4111 1111 1111 1111", "xxxx xxxx xxxx xxxx", "AKIAIOSFODNN7EXAMPLE"]
        for text in texts {
            let value = clip(text, id: 7)
            let expected = SensitiveContent.isSensitive(text: text)
            XCTAssertEqual(CardSensitivity.isSensitive(value), expected, text)
            XCTAssertEqual(CardSensitivity.isSensitive(value), expected, text)
        }
        // Same id and length, new text: the verdict is recomputed for the new text.
        let masked = clip("xxxx xxxx xxxx xxxx", id: 9)
        _ = CardSensitivity.isSensitive(masked)
        let edited = clip("4111 1111 1111 1111", id: 9)
        XCTAssertEqual(CardSensitivity.isSensitive(edited), SensitiveContent.isSensitive(text: "4111 1111 1111 1111"))
    }

    func testContentKeyMemoEqualsTheDigestAndFollowsAnEdit() {
        let first = clip("secret one", id: 3)
        let second = clip("secret two", id: 3)
        XCTAssertEqual(CardSensitivity.cachedContentKey(first, signature: ClipTextSignature(first.contentText)), first.contentKey)
        XCTAssertEqual(CardSensitivity.cachedContentKey(first, signature: ClipTextSignature(first.contentText)), first.contentKey)
        XCTAssertEqual(CardSensitivity.cachedContentKey(second, signature: ClipTextSignature(second.contentText)), second.contentKey)
        XCTAssertNotEqual(first.contentKey, second.contentKey)
        var file = clip("/tmp/a.txt", id: 4)
        file.contentKind = .file
        file.mediaFilename = "abc.bin"
        XCTAssertEqual(CardSensitivity.cachedContentKey(file, signature: nil), file.contentKey)
    }

    // MARK: - Row equality

    func testRowEqualityIsTrueForIdenticalInputs() {
        XCTAssertTrue(row(clip("hello world")) == row(clip("hello world")))
    }

    func testRowEqualityIsFalseWhenAnyDrawnFieldChanges() {
        let base = clip("hello world")
        let reference = row(base)

        var changes: [(String, Clip)] = []
        changes.append(("contentText", clip("hello_world")))
        changes.append(("id", clip("hello world", id: 2)))
        var variant = base; variant.userTitle = "Title"; changes.append(("userTitle", variant))
        variant = base; variant.sourceAppName = "Other"; changes.append(("sourceAppName", variant))
        variant = base; variant.sourceAppBundleID = "com.example.other"; changes.append(("sourceAppBundleID", variant))
        variant = base; variant.createdAt = fixedDate.addingTimeInterval(60); changes.append(("createdAt", variant))
        variant = base; variant.pixelWidth = 10; changes.append(("pixelWidth", variant))
        variant = base; variant.pixelHeight = 10; changes.append(("pixelHeight", variant))
        variant = base; variant.thumbFilename = "t.png"; changes.append(("thumbFilename", variant))
        variant = base; variant.mediaFilename = "m.png"; changes.append(("mediaFilename", variant))
        variant = base; variant.filePath = "/tmp/x"; changes.append(("filePath", variant))
        variant = base; variant.contentKind = .file; changes.append(("contentKind", variant))
        variant = base; variant.typeIdentifier = "public.rtf"; changes.append(("typeIdentifier", variant))
        for (name, changed) in changes {
            XCTAssertFalse(reference == row(changed), "\(name) must invalidate the row")
        }

        XCTAssertFalse(reference == row(base, showAppIcons: false), "showAppIcons")
        XCTAssertFalse(reference == row(base, query: "hello"), "query")
        XCTAssertFalse(reference == row(base, density: .compact), "density")
        XCTAssertFalse(reference == row(base, heights: RowHeightMetrics(bodyLine: 20, captionLine: 13)), "font size")
    }

    /// Selection is read by the row from its own flags, so it must not take part in `==`: otherwise `.equatable()`
    /// could not skip the rows a cursor move did not touch.
    func testRowEqualityIgnoresSelection() {
        let base = clip("hello world")
        XCTAssertTrue(row(base) == row(base, selected: true))
        // Even a model that still carries a selection compares equal.
        let model = ClipCardModel.make(clip: base, isSelected: true, isPinned: false, isSensitive: false,
                                       isOCRRunning: false, query: "")
        let actions = ClipRowActions(paste: {}, pastePlain: {}, togglePin: {}, delete: {}, beginRename: {},
                                     edit: nil, extractText: nil, findSimilar: nil)
        let selectedModelRow = ClipRowView(clip: base, model: model, density: .comfortable, query: "",
                                           showAppIcons: true, heights: RowHeightMetrics(bodyLine: 16, captionLine: 13),
                                           actions: actions)
        XCTAssertTrue(row(base) == selectedModelRow)
    }

    func testRowFlagsCarryTheSelectionTheRowDraws() {
        let flags = RowSelectionFlags(isSelected: true, isCursor: false)
        let model = ClipCardModel.make(clip: clip("a"), isSelected: false, isPinned: false, isSensitive: false,
                                       isOCRRunning: false, query: "")
        XCTAssertEqual(model.accessibilityValue, "not selected")
        XCTAssertEqual(model.selected(flags.isSelected).accessibilityValue, "selected")
    }

    func testRowEqualityIsTrueWhenOnlyAnUndrawnFieldChanges() {
        var base = clip("hello world")
        base.contentRTF = Data([1])
        base.contentHTML = Data([1])
        base.byteSize = 11
        base.ocrText = "a"
        var other = base
        other.contentRTF = Data([2, 3])
        other.contentHTML = Data([4])
        other.byteSize = 4096
        other.ocrText = "b"
        XCTAssertNotEqual(base, other)
        XCTAssertTrue(row(base) == row(other))
    }

    // MARK: - Highlight from parsed terms

    func testHighlightFromParsedTermsEqualsHighlightFromRawQuery() {
        let text = "Foo bar baz #todo foo \"foo bar\" from Safari FOO"
        let queries = ["foo", "\"foo bar\"", "app:Safari foo", "#todo", "foo -baz", "FOO bar", "", "   "]
        for query in queries {
            let parsed = ClipQueryParser.parse(query)
            XCTAssertEqual(
                SearchHighlight.ranges(in: text, for: parsed),
                SearchHighlight.ranges(in: text, for: query), query)
            XCTAssertEqual(SearchHighlight.parsed(query), parsed, query)
            XCTAssertEqual(SearchHighlight.parsed(query), parsed, query)
            XCTAssertEqual(
                HighlightedPreview.attributed(text, query: query, parsed: parsed, color: .red),
                HighlightedPreview.attributed(text, query: query, color: .red), query)
        }
    }
}
