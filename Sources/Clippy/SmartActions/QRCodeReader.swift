import Foundation
import Vision

/// Reads QR codes in image clips with Vision, so a screenshot of a code offers its link or text.
/// Synchronous and thread-safe; callers run it off the main thread.
enum QRCodeReader {
    /// The most codes read from one image.
    static let maxCodes = 3

    /// Payloads of the QR codes in the image at `url`, in Vision's order, without duplicates.
    static func payloads(inImageAt url: URL) -> [String] {
        guard let image = OCRService.loadCGImage(from: url) else { return [] }
        return payloads(in: image)
    }

    /// Payloads of the QR codes in `image`.
    static func payloads(in image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            ClippyLog.warning("QR detection failed: \(error)", category: ClippyLog.storage)
            return []
        }
        var seen = Set<String>()
        var result: [String] = []
        for observation in request.results ?? [] {
            guard let payload = observation.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !payload.isEmpty, seen.insert(payload).inserted else { continue }
            result.append(payload)
            if result.count == maxCodes { break }
        }
        return result
    }

    /// Actions for decoded payloads: a web link opens (and copies clean when it carries tracking);
    /// every payload can be copied as text.
    static func actions(for payloads: [String]) -> [SmartAction] {
        var actions: [SmartAction] = []
        for payload in payloads {
            if let url = URL(string: payload), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
               url.host != nil {
                actions += SmartActionDetector.linkActions(url: url, matchedText: payload)
            }
            actions.append(.copyCodeText(payload))
        }
        var seen = Set<String>()
        return actions.filter { seen.insert($0.id).inserted }.prefix(SmartActionDetector.maxActions).map { $0 }
    }
}
