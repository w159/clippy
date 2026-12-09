import AppKit
import XCTest
@testable import Clippy

/// The main thread only selects raw pasteboard bytes; decoding happens later off-main.
final class ImageCaptureOffMainTests: XCTestCase {
    private func candidates(_ board: [NSPasteboard.PasteboardType: Data], cap: Int = 1_000) -> [ClipboardMonitor.RawImage] {
        ClipboardMonitor.rawImageCandidates(read: { board[$0] }, maxEncodedBytes: cap)
    }

    func testPNGWinsAlone() {
        let png = Data([1]), tiff = Data([2])
        XCTAssertEqual(candidates([.png: png, .tiff: tiff]), [.png(png)])
    }

    func testEncodedFlavorsInOrderThenPDFAndOverCapSkipped() {
        let jpeg = Data([1]), tiff = Data([2]), pdf = Data([3]), huge = Data(count: 2_000)
        XCTAssertEqual(candidates([ClipboardMonitor.jpegType: jpeg, .tiff: tiff, .pdf: pdf]),
                       [.encoded(jpeg), .encoded(tiff), .pdf(pdf)])
        XCTAssertEqual(candidates([ClipboardMonitor.heicType: huge, .tiff: tiff]), [.encoded(tiff)])
        XCTAssertEqual(candidates([:]), [])
    }

    func testDecodeFallsThroughToTheFirstValidCandidate() throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let tiff = try XCTUnwrap(rep.tiffRepresentation)
        let result = ClipboardMonitor.png(from: [.encoded(Data([0, 1, 2])), .encoded(tiff)])
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.isNativePNG, false)
        XCTAssertEqual(ClipboardMonitor.png(from: [.png(Data([9]))])?.isNativePNG, true)
        XCTAssertNil(ClipboardMonitor.png(from: [.encoded(Data([0]))]))
    }
}
