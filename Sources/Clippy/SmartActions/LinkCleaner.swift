import Foundation

/// Removes click-tracking parameters (utm_*, fbclid, gclid and the like) from web links.
/// Pure and thread-safe: used by capture (off the main thread), the inspector, the context menu
/// and the "Remove link tracking" transform.
enum LinkCleaner {
    /// Query parameters that only identify a click or campaign, on any site. Compared lowercased.
    static let trackingParameters: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "mc_cid", "mc_eid",
        "igshid", "igsh", "yclid", "twclid", "ttclid", "li_fat_id", "_hsenc", "_hsmi", "__hssc", "__hstc",
        "__hsfp", "hsctatracking", "mkt_tok", "oly_anon_id", "oly_enc_id", "vero_conv", "vero_id", "wickedid",
        "rb_clickid", "s_cid", "_openstat", "srsltid", "ref_src", "ref_url", "_ga", "_gl", "epik", "sc_cid",
    ]

    /// Prefixes that mark a whole family of campaign parameters.
    static let trackingPrefixes = ["utm_"]

    /// Parameters that are tracking only on one site (elsewhere the same name can carry meaning).
    /// Keys are registrable domains; a subdomain matches its domain.
    static let siteParameters: [String: Set<String>] = [
        "youtube.com": ["si", "pp"],
        "youtu.be": ["si"],
        "spotify.com": ["si"],
        "x.com": ["s", "t"],
        "twitter.com": ["s", "t"],
        "tiktok.com": ["_r", "_t", "is_from_webapp", "sender_device", "is_copy_url", "share_app_id"],
        "linkedin.com": ["trk", "trackingid", "lipi", "rcm", "midtoken", "midsig", "trkemail", "eid"],
        "reddit.com": ["share_id"],
    ]

    /// The longest text treated as a single link; anything longer is not a copied URL.
    static let maxLinkLength = 8_192

    /// The cleaned form of `text` when `text` (trimmed) is one http(s) link carrying tracking parameters;
    /// nil when it is not a single web link or there is nothing to remove.
    static func cleaned(_ text: String) -> String? {
        // A long clip is never one link: skip it before trimming copies the whole text.
        guard text.utf8.count <= maxLinkLength + 256 else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxLinkLength,
              !trimmed.contains(where: { $0.isWhitespace }) else { return nil }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(), !host.isEmpty,
              let items = components.percentEncodedQueryItems, !items.isEmpty else { return nil }
        let siteNames = siteParameterNames(forHost: host)
        let kept = items.filter { !isTracking($0.name, siteNames: siteNames) }
        guard kept.count < items.count else { return nil }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        guard let result = components.string, result != trimmed else { return nil }
        return result
    }

    /// True when `text` is a single web link that `cleaned(_:)` would change.
    static func hasTracking(_ text: String) -> Bool { cleaned(text) != nil }

    /// `text` with every http(s) link in it cleaned; other text is kept byte for byte.
    static func cleanAll(in text: String) -> String {
        guard text.contains("://"), let detector = linkDetector else { return text }
        let whole = NSRange(text.startIndex..., in: text)
        var result = text
        // Replace from the end so earlier ranges stay valid.
        for match in detector.matches(in: text, options: [], range: whole).reversed() {
            guard let range = Range(match.range, in: text), let replacement = cleaned(String(text[range])),
                  let target = Range(match.range, in: result) else { continue }
            result.replaceSubrange(target, with: replacement)
        }
        return result
    }

    /// Site-specific names for `host` (lowercased), matched on the domain or any subdomain of it.
    static func siteParameterNames(forHost host: String) -> Set<String> {
        var names = Set<String>()
        for (domain, parameters) in siteParameters where host == domain || host.hasSuffix("." + domain) {
            names.formUnion(parameters)
        }
        return names
    }

    private static func isTracking(_ name: String, siteNames: Set<String>) -> Bool {
        let lowered = name.lowercased()
        if trackingParameters.contains(lowered) || siteNames.contains(lowered) { return true }
        return trackingPrefixes.contains { lowered.hasPrefix($0) }
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
}
