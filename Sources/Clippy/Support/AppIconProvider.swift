import AppKit
import SwiftUI

/// Resolves source-app bundle ids to their real icons and to a dominant
/// color derived from the icon, which drives per-app card tinting (the
/// Paste-style look). Everything is cached; icon lookups and pixel
/// averaging only happen once per app. Lookups run on a background task: `icon(forBundleID:)` returns nil
/// (callers draw their placeholder) until the icon has loaded, and views that read it re-render when it lands.
@MainActor
@Observable
final class AppIconProvider {
    static let shared = AppIconProvider()

    /// One observable slot per bundle id. A view observes only the slots it read, so a finished load
    /// invalidates the views showing that app, not every view that read any icon.
    @MainActor @Observable
    final class IconSlot {
        var image: NSImage?
    }

    /// The slots themselves are not observed (only each slot's `image` is).
    @ObservationIgnored private var slots: [String: IconSlot] = [:]
    @ObservationIgnored private var colorCache: [String: NSColor] = [:]
    @ObservationIgnored private var missingBundleIDs: Set<String> = []
    @ObservationIgnored private var loading: Set<String> = []

    private init() {}

    /// The icon when it is cached, else nil and a background load that fills it in.
    func icon(forBundleID bundleID: String?) -> NSImage? {
        guard let bundleID, !missingBundleIDs.contains(bundleID) else { return nil }
        let iconSlot = slot(for: bundleID)
        // Reading `image` registers this view on this bundle id's slot alone.
        if let cached = iconSlot.image { return cached }
        startLoading(bundleID)
        return nil
    }

    /// True once `bundleID` has a cached icon.
    func hasCachedIcon(forBundleID bundleID: String) -> Bool { slots[bundleID]?.image != nil }

    private func slot(for bundleID: String) -> IconSlot {
        if let existing = slots[bundleID] { return existing }
        let created = IconSlot()
        slots[bundleID] = created
        return created
    }

    private func startLoading(_ bundleID: String) {
        guard loading.insert(bundleID).inserted else { return }
        Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { Self.loadIcon(bundleID) }.value
            self?.finishLoading(bundleID, loaded)
        }
    }

    private func finishLoading(_ bundleID: String, _ loaded: LoadedIcon) {
        loading.remove(bundleID)
        if let image = loaded.image {
            slot(for: bundleID).image = image
        } else {
            missingBundleIDs.insert(bundleID)
        }
    }

    /// An icon produced off the main actor and handed over once; nothing else holds the image while it moves.
    private struct LoadedIcon: @unchecked Sendable {
        let image: NSImage?
    }

    /// Resolves the app and its icon. Runs off the main thread: both calls hit LaunchServices and the disk.
    nonisolated private static func loadIcon(_ bundleID: String) -> LoadedIcon {
        if bundleID == SourceAppTracker.universalClipboardBundleID {
            // Not an app: a copy from another device through Universal Clipboard.
            let symbol = NSImage(systemSymbolName: "laptopcomputer.and.iphone", accessibilityDescription: "Universal Clipboard")
            symbol?.size = NSSize(width: 32, height: 32)
            return LoadedIcon(image: symbol)
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return LoadedIcon(image: nil)
        }
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 32, height: 32)
        return LoadedIcon(image: icon)
    }

    func dominantColor(forBundleID bundleID: String?) -> Color? {
        guard let bundleID else { return nil }
        if let cached = colorCache[bundleID] { return Color(nsColor: cached) }
        guard let icon = icon(forBundleID: bundleID),
              let averaged = Self.averageColor(of: icon)
        else { return nil }
        colorCache[bundleID] = averaged
        return Color(nsColor: averaged)
    }

    /// Average of the icon's opaque pixels, then normalized into a band
    /// that works as a tint in both light and dark mode: enough saturation
    /// to read as a color, brightness clamped away from white and black.
    private static func averageColor(of image: NSImage) -> NSColor? {
        let side = 8
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: side * 4,
            bitsPerPixel: 32
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(
            in: NSRect(x: 0, y: 0, width: side, height: side),
            from: .zero,
            operation: .copy,
            fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()

        var red = 0.0, green = 0.0, blue = 0.0, count = 0.0
        for row in 0..<side {
            for column in 0..<side {
                guard let pixel = rep.colorAt(x: column, y: row), pixel.alphaComponent > 0.3 else { continue }
                red += pixel.redComponent
                green += pixel.greenComponent
                blue += pixel.blueComponent
                count += 1
            }
        }
        guard count > 0 else { return nil }

        let averaged = NSColor(
            red: red / count,
            green: green / count,
            blue: blue / count,
            alpha: 1
        )
        guard let rgb = averaged.usingColorSpace(.deviceRGB) else { return averaged }

        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        rgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return NSColor(
            hue: hue,
            saturation: min(max(saturation * 1.4, 0.40), 0.85),
            brightness: min(max(brightness, 0.55), 0.85),
            alpha: 1
        )
    }
}
