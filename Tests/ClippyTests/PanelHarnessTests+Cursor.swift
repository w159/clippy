import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// The cursor as a person sees it: the window as the window server drew it, before and after an arrow press.
extension PanelHarnessTests {
    /// The rows no longer redraw as a whole on a cursor move, so this checks the screen, not the counters: the
    /// highlight leaves the first row for the second, and comes back.
    func testCursorHighlightMovesOnScreen() throws {
        try openPanel(appearance: .aqua)
        pump(seconds: 0.5)
        let first = try listPixels("52-cursor-first-row")
        press(.downArrow)
        pump(seconds: 0.4)
        let second = try listPixels("53-cursor-second-row")
        press(.upArrow)
        pump(seconds: 0.4)
        let back = try listPixels("54-cursor-back")

        // Two rows' fill, outline and tile change: thousands of pixels. A minute passing under "53m ago" is far less.
        let moved = Self.differingPixels(first, second)
        let returned = Self.differingPixels(first, back)
        print("MEASURE cursor.highlight.moved \(moved) px, back \(returned) px")
        XCTAssertGreaterThan(moved, 5_000, "Down Arrow must move the highlight on screen")
        XCTAssertLessThan(returned, moved / 5, "Up Arrow must bring the same highlight back")
    }

    /// The inspector's text becomes selectable when the pointer reaches it: double-click a word, copy it.
    func testInspectorTextCanBeSelectedAndCopied() throws {
        try openPanel(appearance: .aqua)
        press(.downArrow)
        pump(seconds: 0.5)
        let content = try XCTUnwrap(LayoutProbe.shared.frames["detail.content"], "no inspector content frame")
        let word = windowPoint(fromGlobal: CGPoint(x: content.minX + 24, y: content.minY + 16))
        hover(at: word)
        pump(seconds: 0.4)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        click(at: word)
        click(at: word, clickCount: 2)
        pump(seconds: 0.3)
        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        let copied = pasteboard.string(forType: .string) ?? ""
        print("MEASURE inspector.selection \"\(copied)\"")
        XCTAssertFalse(copied.isEmpty, "a double-click selects a word that Copy copies")
        XCTAssertTrue(store.clips.contains { $0.contentText.contains(copied) }, "copied \"\(copied)\"")
    }

    /// The clip list, cropped from a screenshot of the window.
    private func listPixels(_ name: String) throws -> [UInt8] {
        screenshot(name)
        let list = try XCTUnwrap(LayoutProbe.shared.frames["list.column"], "no list frame recorded")
        let image = try XCTUnwrap(NSImage(contentsOf: shotDirectory.appendingPathComponent("\(name).png"))?
            .cgImage(forProposedRect: nil, context: nil, hints: nil), "no screenshot")
        let scale = CGFloat(image.width) / window.frame.width
        let area = CGRect(x: list.minX * scale, y: list.minY * scale, width: list.width * scale, height: list.height * scale)
        let crop = try XCTUnwrap(image.cropping(to: area.integral))
        var pixels = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: crop.width, height: crop.height, bitsPerComponent: 8,
                bytesPerRow: crop.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        }
        return pixels
    }

    /// Pixels whose red, green or blue differs by more than 8 of 255.
    private static func differingPixels(_ a: [UInt8], _ b: [UInt8]) -> Int {
        guard a.count == b.count else { return max(a.count, b.count) / 4 }
        return stride(from: 0, to: a.count, by: 4).count { pixel in
            (0..<3).contains { abs(Int(a[pixel + $0]) - Int(b[pixel + $0])) > 8 }
        }
    }
}
