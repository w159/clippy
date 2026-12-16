import XCTest
@testable import Clippy

final class ClipContextMenuModelTests: XCTestCase {
    private func context(_ kind: ClipContentKind, imageLike: Bool = false, timeline: Bool = true,
                         suggestions: Bool = true, sensitive: Bool = false) -> ClipContextMenuContext {
        let clip = Clip(id: 1, contentText: "hello", contentRTF: nil, contentHTML: nil, typeIdentifier: "public.utf8-plain-text",
                        sourceAppBundleID: nil, sourceAppName: nil, createdAt: Date(), contentKind: kind)
        return ClipContextMenuContext(kind: kind, isImageLike: imageLike, offersShowInTimeline: timeline,
                                      suggestionsEnabled: suggestions,
                                      features: ClipFeatureMenuPolicy.items(for: clip, isSensitive: sensitive))
    }

    func testAtMostThreeGroupsForEveryKind() {
        for kind in [ClipContentKind.text, .image, .file] {
            for sensitive in [false, true] {
                let model = ClipContextMenuModel(context(kind, imageLike: kind == .image, sensitive: sensitive))
                XCTAssertLessThanOrEqual(model.groups.count, 3, "\(kind) sensitive=\(sensitive)")
            }
        }
    }

    func testTextClipKeepsEveryPreviousAction() {
        let actions = Set(ClipContextMenuModel(context(.text)).allActions)
        let expected: Set<ClipContextMenuAction> = [
            .paste, .pasteAlternate, .edit, .externalEditor, .rename, .togglePin, .categories, .showInTimeline,
            .aiActions, .findSimilar, .quickLook, .pasteStack, .appendClipboard, .transform, .semantic, .share, .delete
        ]
        XCTAssertEqual(actions, expected)
    }

    func testCleanLinkAppearsOnlyForATrackedLinkThatIsNotSensitive() {
        var tracked = context(.text)
        tracked.hasCleanLink = true
        XCTAssertTrue(ClipContextMenuModel(tracked).groups[0].contains(.action(.copyCleanLink)))
        XCTAssertFalse(ClipContextMenuModel(context(.text)).allActions.contains(.copyCleanLink))
        var secret = context(.text, sensitive: true)
        secret.hasCleanLink = true
        secret.isSensitive = true
        XCTAssertFalse(ClipContextMenuModel(secret).allActions.contains(.copyCleanLink))
    }

    func testShareIsOfferedForEveryKindButNotForSensitiveClips() {
        XCTAssertTrue(ClipContextMenuModel(context(.text)).groups[0].contains(.action(.share)))
        XCTAssertTrue(ClipContextMenuModel(context(.image, imageLike: true)).allActions.contains(.share))
        XCTAssertTrue(ClipContextMenuModel(context(.file)).allActions.contains(.share))
        XCTAssertFalse(ClipContextMenuModel(context(.text, sensitive: true)).allActions.contains(.share))
    }

    func testImageAndFileActions() {
        let image = Set(ClipContextMenuModel(context(.image, imageLike: true)).allActions)
        XCTAssertTrue(image.isSuperset(of: [.paste, .extractText, .quickLook, .pasteStack, .semantic, .rename, .delete]))
        // Viewing, editing and reading the text of an image sit at the top level, as Edit does for text.
        let top = ClipContextMenuModel(context(.image, imageLike: true)).groups[0]
        XCTAssertEqual(top.prefix(4), [.action(.paste), .action(.quickLook), .action(.edit), .action(.extractText)])
        let imageFile = ClipContextMenuModel(context(.file, imageLike: true))
        XCTAssertTrue(imageFile.groups[0].contains(.action(.quickLook)))
        XCTAssertFalse(imageFile.allActions.contains(.edit), "an image file is edited in its own app")
        let file = Set(ClipContextMenuModel(context(.file)).allActions)
        XCTAssertTrue(file.isSuperset(of: [.paste, .moveHere, .quickLook, .pasteStack, .delete]))
    }

    func testConditionalItemsDropOut() {
        let actions = Set(ClipContextMenuModel(context(.text, timeline: false, suggestions: false)).allActions)
        XCTAssertFalse(actions.contains(.showInTimeline))
        XCTAssertFalse(actions.contains(.findSimilar))
    }

    func testSensitiveClipGetsNoFeatureItems() {
        let actions = Set(ClipContextMenuModel(context(.text, sensitive: true)).allActions)
        XCTAssertTrue(actions.isDisjoint(with: [.quickLook, .pasteStack, .appendClipboard, .transform, .semantic, .share]))
    }

    func testDeleteIsLastAndSubmenusAreOneLevel() {
        let model = ClipContextMenuModel(context(.text))
        XCTAssertEqual(model.groups.last, [.action(.delete)])
        let submenus = model.groups.flatMap { $0 }.filter { if case .submenu = $0 { return true } else { return false } }
        XCTAssertEqual(submenus.count, 1)
        XCTAssertTrue(model.groups.first?.contains(.action(.paste)) == true)
        XCTAssertTrue(model.groups.first?.contains(.action(.togglePin)) == true)
        XCTAssertTrue(model.groups.first?.contains(.action(.edit)) == true)
    }
}
