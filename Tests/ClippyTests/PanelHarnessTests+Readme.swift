import AppKit
import SwiftUI
import XCTest
@testable import Clippy

/// Takes the README pictures (`img/clippy_<name>_<light|dark>.png`): the panel, its smart actions and Settings at
/// their default sizes, with invented sample clips. Runs only in the "README pictures" CI job
/// (`CLIPPY_README_PICTURES=1`), which provides the 2x display the pictures are taken on.
extension PanelHarnessTests {
    func testReadmePictures() throws {
        guard ProcessInfo.processInfo.environment["CLIPPY_README_PICTURES"] == "1" else {
            throw XCTSkip("Set CLIPPY_README_PICTURES=1 (and use a 2x display) to take the README pictures")
        }
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            try openPanel(appearance: appearance, size: Self.defaultPanelSize, seed: readmeStore)
            // The newest clip is an image; its preview, the row thumbnail and the app icons load in the background.
            pump(seconds: 2)
            try takeReadmePicture("clippy_panel_\(suffix)")

            press(.downArrow)
            pump(seconds: 1.5)  // the inspector's settle delay and the data detectors
            XCTAssertEqual(SmartActionDetector.actions(for: Self.readmeEventText).count, 3,
                           "the selected clip offers a date, an address and a phone number")
            try takeReadmePicture("clippy_smart_actions_\(suffix)")

            showSettingsWindow(pane: .appearance, appearance: appearance)
            pump(seconds: 1.5)
            try takeReadmePicture("clippy_settings_\(suffix)")
        }
    }

    // MARK: - Sample clips

    /// Two to three weeks ahead, so the date is always one Clippy offers to add to a calendar. Short lines, so the
    /// inspector shows the clip, its actions and its details without scrolling.
    private static var readmeEventText: String {
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.nextDate(after: Date().addingTimeInterval(14 * 86_400), matching: DateComponents(weekday: 5),
                                    matchingPolicy: .nextTime) ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return "Site visit: \(formatter.string(from: day)), 10:00 AM\n24 Harbor Lane, Salem, OR 97301\nFront desk: (503) 555-0142"
    }

    private struct Sample {
        let text: String
        let app: String
        let bundleID: String
        let minutesAgo: Double
        var category: String?
    }

    /// Everything here is made up: example.com, a 555 number, no real person, company or file.
    private static var readmeSamples: [Sample] {
        [
            Sample(text: readmeEventText, app: "Mail", bundleID: "com.apple.mail", minutesAgo: 3),
            Sample(text: "https://www.example.com/guides/color-contrast?utm_source=newsletter&utm_campaign=spring",
                   app: "Safari", bundleID: "com.apple.Safari", minutesAgo: 6),
            Sample(text: "let total = items.reduce(0) { $0 + $1.price * $1.quantity }", app: "TextEdit",
                   bundleID: "com.apple.TextEdit", minutesAgo: 11),
            Sample(text: "#0F766E", app: "Digital Color Meter", bundleID: "com.apple.DigitalColorMeter", minutesAgo: 14),
            Sample(text: "Meeting notes: ship the new sign-up page on Friday, then review the numbers", app: "Notes",
                   bundleID: "com.apple.Notes", minutesAgo: 22),
            Sample(text: "support@example.com", app: "Mail", bundleID: "com.apple.mail", minutesAgo: 27),
            Sample(text: "git switch -c feature/new-header", app: "Terminal", bundleID: "com.apple.Terminal", minutesAgo: 35),
            Sample(text: "Lunch order: two veggie wraps, one lentil soup", app: "Messages",
                   bundleID: "com.apple.MobileSMS", minutesAgo: 41),
            Sample(text: "Thanks for the quick turnaround. The new version looks great.", app: "Mail",
                   bundleID: "com.apple.mail", minutesAgo: 52, category: "Replies"),
            Sample(text: "Our office is open Monday to Friday, 9 to 5.", app: "Notes", bundleID: "com.apple.Notes",
                   minutesAgo: 55, category: "Replies"),
            Sample(text: "Invoice terms: net 30, by bank transfer", app: "Notes", bundleID: "com.apple.Notes",
                   minutesAgo: 57, category: "Work"),
        ]
    }

    private func readmeStore() throws -> ClipStore {
        let database = try makeTestDatabase(self)
        let categories = [
            "Work": try database.createCategory(named: "Work", colorHex: "#2F6FEB", iconKind: .symbol, iconValue: "briefcase"),
            "Replies": try database.createCategory(named: "Replies", colorHex: "#16A34A", iconKind: .symbol,
                                                   iconValue: "bubble.left.fill"),
        ]
        for sample in Self.readmeSamples {
            var clip = makeTextClip(sample.text, createdAt: Date().addingTimeInterval(-sample.minutesAgo * 60))
            clip.sourceAppName = sample.app
            clip.sourceAppBundleID = sample.bundleID
            try database.saveCapturedClip(&clip, cap: 1000)
            guard let name = sample.category, let categoryID = categories[name]?.id else { continue }
            let clipID = try XCTUnwrap(try database.allClips().first { $0.contentText == sample.text }?.id)
            try database.setClip(clipID, inCategory: categoryID, true)
        }

        // Rows and the inspector read image files from the app's own media store.
        let media = ClipDatabase.shared.media
        let stored = try media.store(pngData: try sampleChartPNG())
        addTeardownBlock { media.delete(filenames: [stored.mediaFilename, stored.thumbFilename]) }
        var image = makeTextClip("", createdAt: Date().addingTimeInterval(-60))
        image.contentKind = .image
        image.typeIdentifier = "public.png"
        image.mediaFilename = stored.mediaFilename
        image.thumbFilename = stored.thumbFilename
        image.pixelWidth = 1200
        image.pixelHeight = 750
        image.ocrText = "Sign-ups per week"
        image.userTitle = "Sign-ups chart"
        image.sourceAppName = "Preview"
        image.sourceAppBundleID = "com.apple.Preview"
        try database.dbQueue.write { [image] connection in
            var row = image
            try row.insert(connection)
        }
        return ClipStore(database: database, pasteboard: NSPasteboard(name: NSPasteboard.Name("ClippyReadme-\(UUID())")))
    }

    /// An invented bar chart, the kind of picture people copy.
    private func sampleChartPNG() throws -> Data {
        let size = NSSize(width: 1200, height: 750)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        NSAttributedString(string: "Sign-ups per week", attributes: [
            .font: NSFont.systemFont(ofSize: 60, weight: .semibold), .foregroundColor: NSColor(white: 0.15, alpha: 1),
        ]).draw(at: NSPoint(x: 80, y: 630))
        for (index, value) in [180.0, 240, 215, 320, 390, 470].enumerated() {
            NSColor(red: 0.06, green: 0.46, blue: 0.43, alpha: index == 5 ? 1 : 0.55).setFill()
            NSBezierPath(roundedRect: NSRect(x: 80 + Double(index) * 180, y: 80, width: 130, height: value),
                         xRadius: 14, yRadius: 14).fill()
        }
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    // MARK: - Windows and capture

    /// Settings in the window `AppDelegate.openSettings` builds, so its title bar is the real one.
    private func showSettingsWindow(pane: SettingsPaneID, appearance: NSAppearance.Name) {
        retireWindow()
        NSApp.appearance = NSAppearance(named: appearance)
        let model = SettingsShellModel(requestedSection: pane.rawValue,
                                       paneDefaults: UserDefaults(suiteName: "clippy.tests.\(UUID().uuidString)"))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.settingsWindowSize),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        AppDelegate.configureSettingsWindow(window, model: model)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = NSHostingView(rootView: SettingsView(model: model).environment(\.appearsActive, true))
        present(window)
        window.makeFirstResponder(nil)  // no focus ring around the search field
    }

    /// Saves the window with its shadow, as a person's own window screenshot has it, from the 2x display.
    private func takeReadmePicture(_ name: String) throws {
        let screen = try XCTUnwrap(NSScreen.screens.first { $0.backingScaleFactor == 2 },
                                   "no 2x display; ci/readme-pictures/retina-display provides one")
        let area = screen.visibleFrame
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        makeKeyInActiveApp(window)
        pump(until: "the window is drawn at 2x") { self.window.backingScaleFactor == 2 }
        pump(seconds: 1)
        XCTAssertTrue(window.isKeyWindow && NSApp.isActive, "an inactive window draws its controls grey")
        let target = shotDirectory.appendingPathComponent("\(name).png")
        XCTAssertTrue(captureWindow(to: target, shadow: true), "captured \(name)")
        let image = try XCTUnwrap(NSImageRep(contentsOf: target))
        XCTAssertGreaterThanOrEqual(image.pixelsWide, Int(window.frame.width) * 2, "\(name) is at 2x")
        print("README picture \(name): \(image.pixelsWide)x\(image.pixelsHigh) pixels")
    }
}
