import AppKit
import XCTest
@testable import Clippy

/// Captures the two-column card grid with image clips, the layout the default rows never exercise: image
/// actions on hover and selection, search with a highlight, and a search corrected for a typo.
extension PanelHarnessTests {
    func testCardGridScreenshots() throws {
        let settings = AppSettings.shared
        let grid = GridPreferences.shared
        let before = (settings.accentTheme, settings.fontSizeBase, settings.cardStyle, settings.cardColorMode,
                      grid.density, grid.columnMode)
        defer {
            (settings.accentTheme, settings.fontSizeBase, settings.cardStyle, settings.cardColorMode,
             grid.density, grid.columnMode) = before
        }
        let previewColumn = UserDefaults.standard.object(forKey: PreviewColumnPreferences.enabledKey)
        defer { UserDefaults.standard.set(previewColumn, forKey: PreviewColumnPreferences.enabledKey) }
        PreviewColumnPreferences.setEnabled(false)
        settings.accentTheme = .purple
        settings.fontSizeBase = 11
        settings.cardStyle = .filled
        settings.cardColorMode = .byApp
        grid.density = .cards
        grid.columnMode = .fixed(2)

        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            try openPanel(appearance: appearance, size: NSSize(width: 792, height: 596))
            // Cards read thumbnails from the app's own media store.
            let stored = try ClipDatabase.shared.media.store(pngData: try samplePNG())
            defer { ClipDatabase.shared.media.delete(filenames: [stored.mediaFilename, stored.thumbFilename]) }
            var image = makeTextClip("", createdAt: Date())
            image.contentKind = .image
            image.typeIdentifier = "public.png"
            image.mediaFilename = stored.mediaFilename
            image.thumbFilename = stored.thumbFilename
            image.pixelWidth = 640
            image.pixelHeight = 360
            image.ocrText = "Deployment finished without errors"
            image.sourceAppName = "Preview"
            image.sourceAppBundleID = "com.apple.Preview"
            let row = image
            try store.database.dbQueue.write { conn in var row = row; try row.insert(conn) }
            pump(until: "image clip listed") { self.store.clips.count == 9 }
            pump(seconds: 1)
            screenshot("60-cards-\(suffix)")
            for (name, query) in [("61-cards-search", "invoice"), ("62-cards-typo", "invioce"), ("63-cards-ocr", "deployment")] {
                store.query = query
                pump(until: "search landed") { !self.store.hasPendingSearch }
                pump(seconds: 0.6)
                screenshot("\(name)-\(suffix)")
            }
            // The preview column shows the image at a readable size.
            PreviewColumnPreferences.setEnabled(true)
            pump(seconds: 1)
            screenshot("64-image-preview-\(suffix)")
            PreviewColumnPreferences.setEnabled(false)
            XCTAssertEqual(store.clips.first?.contentKind, .image, "an image is found by the text in it")
            window.orderOut(nil)
        }
    }

    private func samplePNG() throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 360, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(starting: .systemIndigo, ending: .systemTeal)?.draw(in: NSRect(x: 0, y: 0, width: 640, height: 360), angle: 35)
        NSAttributedString(string: "Deployment finished", attributes: [
            .font: NSFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: NSColor.white,
        ]).draw(at: NSPoint(x: 60, y: 150))
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}
