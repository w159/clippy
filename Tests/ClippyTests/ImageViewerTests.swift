import SwiftUI
import XCTest
@testable import Clippy

final class ImageViewerTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ImageViewerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func makeSource(_ bytes: [UInt8], name: String = "x.png") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    func testExportCopyWritesPrivateCopyNamedAfterClip() throws {
        let source = try makeSource([1, 2, 3, 4])
        let out = tmp.appendingPathComponent("out", isDirectory: true)
        let copy = try ImageViewer.exportCopy(of: source, clipID: 42, title: "a/b:c", in: out)

        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(try Data(contentsOf: copy), Data([1, 2, 3, 4]))
        let perms = try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms?.intValue, 0o600)
        XCTAssertFalse(copy.lastPathComponent.contains("/"))
        XCTAssertTrue(copy.lastPathComponent.hasSuffix("-42.png"), copy.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: source), Data([1, 2, 3, 4]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    /// In a scroll view the preview column drew every image as a 10 pt strip.
    @MainActor func testCheckerboardTakesTheHeightOfItsImage() {
        let image = NSImage(size: NSSize(width: 640, height: 360), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        let view = PreviewCheckerboard { Image(nsImage: image).resizable().scaledToFit() }
            .frame(width: 320).fixedSize(horizontal: false, vertical: true)
        XCTAssertEqual(NSHostingView(rootView: view).fittingSize.height, 180, accuracy: 1)
    }

    /// An edit saved in Preview (or any image app) becomes the clip's image.
    func testEditSavedInTheImageAppUpdatesTheClip() throws {
        func png(_ side: Int) throws -> Data {
            let rep = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        }
        let db = try makeTestDatabase(self)
        let persistence = ClipEditorPersistence(database: db)
        let stored = try db.media.store(pngData: png(8))
        var clip = makeTextClip("")
        clip.contentKind = .image
        clip.mediaFilename = stored.mediaFilename
        clip.pixelWidth = 8
        let row = clip
        let id = try db.dbQueue.write { conn -> Int64 in
            var row = row
            try row.insert(conn)
            return conn.lastInsertedRowID
        }
        let copy = try ImageViewer.exportCopy(of: db.media.url(for: stored.mediaFilename), clipID: id, title: "shot", in: tmp)
        let export = ImageViewer.Export(url: copy, clipID: id, seen: ImageViewer.modified(copy))
        XCTAssertFalse(ImageViewer.isEdited(export), "untouched: nothing to read back")

        try png(5).write(to: copy, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: copy.path)
        XCTAssertTrue(ImageViewer.isEdited(export))
        XCTAssertTrue(ImageViewer.saveEdit(export, persistence: persistence))
        XCTAssertEqual(persistence.fetch(id: id)?.pixelWidth, 5)

        try Data("not an image".utf8).write(to: copy)
        XCTAssertFalse(ImageViewer.saveEdit(export, persistence: persistence), "an unreadable file changes nothing")
        XCTAssertEqual(persistence.fetch(id: id)?.pixelWidth, 5)
        try db.deleteClip(id: id)
        XCTAssertFalse(ImageViewer.saveEdit(export, persistence: persistence), "a deleted clip stays deleted")
    }

    func testReexportOverwritesSameClip() throws {
        let out = tmp.appendingPathComponent("out", isDirectory: true)
        let first = try makeSource([1, 1], name: "a.png")
        let second = try makeSource([2, 2, 2], name: "b.png")
        _ = try ImageViewer.exportCopy(of: first, clipID: 7, title: "shot", in: out)
        let copy = try ImageViewer.exportCopy(of: second, clipID: 7, title: "shot", in: out)

        let files = try FileManager.default.contentsOfDirectory(atPath: out.path)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try Data(contentsOf: copy), Data([2, 2, 2]))
    }

    func testRoutingSendsImagesToViewerAndOtherFilesToQuickLook() {
        XCTAssertEqual(QuickLookRoute.route(kind: .image, fileURL: nil), .imageViewer)
        XCTAssertEqual(QuickLookRoute.route(kind: .file, fileURL: URL(fileURLWithPath: "/tmp/a.PNG")), .imageViewer)
        XCTAssertEqual(QuickLookRoute.route(kind: .file, fileURL: URL(fileURLWithPath: "/tmp/a.heic")), .imageViewer)
        XCTAssertEqual(QuickLookRoute.route(kind: .file, fileURL: URL(fileURLWithPath: "/tmp/a.pdf")), .quickLook)
        XCTAssertEqual(QuickLookRoute.route(kind: .file, fileURL: nil), .quickLook)
        XCTAssertEqual(QuickLookRoute.route(kind: .text, fileURL: nil), .textSheet)
    }

    func testPreferenceRoundTrip() throws {
        let suite = "ImageViewerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(ImageViewerPreference.bundleID(defaults: defaults))
        ImageViewerPreference.setBundleID("com.apple.Preview", defaults: defaults)
        XCTAssertEqual(ImageViewerPreference.bundleID(defaults: defaults), "com.apple.Preview")
        ImageViewerPreference.setBundleID(nil, defaults: defaults)
        XCTAssertNil(ImageViewerPreference.bundleID(defaults: defaults))
        ImageViewerPreference.setBundleID("com.apple.Preview", defaults: defaults)
        ImageViewerPreference.setBundleID("", defaults: defaults)
        XCTAssertNil(ImageViewerPreference.bundleID(defaults: defaults))
    }
}
