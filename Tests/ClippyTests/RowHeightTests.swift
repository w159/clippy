import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// A row that says its height up front must be exactly as tall as the row it replaces, and a row that might not
/// fit must still be measured, so nothing is ever clipped.
@MainActor
final class RowHeightTests: XCTestCase {
    private let system = RowHeightMetrics(bodyLine: 16, captionLine: 13)

    private func height(_ metrics: RowHeightMetrics, _ density: ClipDensity, title: Bool = false, meta: Bool = false,
                        renaming: Bool = false) -> CGFloat? {
        metrics.fixedHeight(density: density, titleBadge: title, metaBadge: meta, isRenaming: renaming)
    }

    func testRowsThatFitHaveTheDensityHeight() {
        XCTAssertEqual(height(system, .comfortable), GridMetrics.comfortableRowHeight)
        XCTAssertEqual(height(system, .compact), GridMetrics.compactRowHeight)
    }

    func testRowsThatMightNotFitAreMeasured() {
        XCTAssertNil(height(system, .comfortable, meta: true), "an OCR match badge makes the second line taller")
        XCTAssertNil(height(system, .comfortable, renaming: true), "the rename field is an AppKit view")
        XCTAssertNil(height(system, .compact, renaming: true))
        XCTAssertNil(height(RowHeightMetrics(bodyLine: 23, captionLine: 13), .comfortable), "a tall font")
        XCTAssertNil(height(RowHeightMetrics(bodyLine: 25, captionLine: 13), .compact), "a tall font")
        XCTAssertNil(height(system, .cards), "cards size themselves")
    }

    /// The default font at every size the Appearance slider offers.
    func testSystemFontFitsAtEverySize() {
        for size in 11...16 {
            let font = NSFont.systemFont(ofSize: CGFloat(size), weight: .medium)
            let line = (font.ascender - font.descender + max(0, font.leading)).rounded(.up)
            let metrics = RowHeightMetrics(bodyLine: line, captionLine: 13)
            XCTAssertNotNil(height(metrics, .comfortable), "\(size) pt")
            XCTAssertNotNil(height(metrics, .compact), "\(size) pt")
        }
    }

    /// Lays out real rows and compares the height with and without the shortcut.
    func testFixedHeightEqualsTheMeasuredHeight() {
        // Lines so tall that `fixedHeight` declines: the same row, measured.
        let measured = RowHeightMetrics(bodyLine: 1000, captionLine: 1000)
        let texts = ["short", String(repeating: "long line of text ", count: 40), "two\nlines"]
        for density in [ClipDensity.comfortable, .compact] {
            for text in texts {
                for sensitive in [false, true] {
                    let live = RowHeightMetrics(settings: .shared)
                    XCTAssertEqual(rowSize(text, density, sensitive, live), rowSize(text, density, sensitive, measured),
                                   "\(density) sensitive \(sensitive): \(text.prefix(12))")
                }
            }
        }
    }

    private func rowSize(_ text: String, _ density: ClipDensity, _ sensitive: Bool, _ heights: RowHeightMetrics) -> CGSize {
        var clip = makeTextClip(text, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        clip.id = 1
        clip.sourceAppName = "Notes"
        let model = ClipCardModel.make(clip: clip, isSelected: false, isPinned: true, isSensitive: sensitive,
                                       isOCRRunning: false, query: "")
        let actions = ClipRowActions(paste: {}, pastePlain: {}, togglePin: {}, delete: {}, beginRename: {},
                                     edit: nil, extractText: nil, findSimilar: nil)
        let row = ClipRowView(clip: clip, model: model, density: density, query: "", showAppIcons: false,
                              heights: heights, actions: actions)
        let host = NSHostingView(rootView: row.frame(width: 360).clippyDesignSystem())
        return host.fittingSize
    }

    func testInspectorTextIsSelectableFromThePointerEnteringUntilTheNextClip() {
        var selection = InspectorTextSelection()
        XCTAssertFalse(selection.isEnabled)
        selection.pointer(inside: true)
        XCTAssertTrue(selection.isEnabled)
        selection.clipChanged()
        XCTAssertTrue(selection.isEnabled, "the pointer is still there")
        selection.pointer(inside: false)
        XCTAssertTrue(selection.isEnabled, "a selection survives the pointer leaving, so it can be copied")
        selection.clipChanged()
        XCTAssertFalse(selection.isEnabled)
    }

    /// The bar compares what it draws and ignores its closures, which act on the clip under the cursor.
    func testInspectorBarIsRebuiltOnlyWhenItsButtonsChange() {
        let box = ClipShareBox()
        func bar(sensitive: Bool = false, image: Bool = false, share: Bool = true, box: ClipShareBox,
                 paste: (() -> Void)? = {}) -> InspectorActionBar {
            InspectorActionBar(isSensitive: sensitive, isImageLike: image, canShare: share, shareBox: box,
                               onPaste: paste, onQuickLook: {})
        }
        XCTAssertTrue(bar(box: box) == bar(box: box))
        XCTAssertFalse(bar(box: box) == bar(sensitive: true, box: box))
        XCTAssertFalse(bar(box: box) == bar(image: true, box: box))
        XCTAssertFalse(bar(box: box) == bar(share: false, box: box))
        XCTAssertFalse(bar(box: box) == bar(box: ClipShareBox()))
        XCTAssertFalse(bar(box: box) == bar(box: box, paste: nil))
    }
}
