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
