import SwiftUI
import Observation

// Theme-derived computed properties of AppSettings. The token cache storage
// (cachedTokensStorage) stays in AppSettings.swift because extensions cannot hold
// stored properties; the validity flag lives in `ThemeCacheGate` below.

/// Whether `AppSettings.cachedTokensStorage` is still current. Cleared by the observation
/// callback armed when the tokens were resolved, so a cache hit costs no UserDefaults reads
/// (the old per-access signature read and hashed ~18 inputs on every `theme` access).
@MainActor
private final class ThemeCacheGate {
    static let shared = ThemeCacheGate()
    var isValid = false
    /// Out-of-band inputs that change without an observed mutation (see `theme`).
    var hostIsDark: Bool?
    var epoch = 0
}

extension AppSettings {
    var theme: ThemeTokens {
        // Register every input with the caller's observation scope without reading UserDefaults,
        // so a view that reads `theme` still re-renders when any of them changes.
        registerThemeInputs()
        let gate = ThemeCacheGate.shared
        let host = hostColorSchemeIsDark
        let epoch = Theme.appearanceEpoch
        // hostColorSchemeChanged is a silent write and the epoch flips via KVO, so both are compared directly.
        if gate.isValid, gate.hostIsDark == host, gate.epoch == epoch, let cached = cachedTokensStorage {
            return cached
        }
        // Resolve under tracking: the first mutation of any input invalidates the cache.
        let resolved = withObservationTracking {
            _ = tokenSignature
            return Theme.tokens(self)
        } onChange: {
            MainActor.assumeIsolated { ThemeCacheGate.shared.isValid = false }
        }
        cachedTokensStorage = resolved
        gate.hostIsDark = host
        gate.epoch = epoch
        gate.isValid = true
        return resolved
    }

    /// Reports a read of every input Theme.tokens consults to the current observation scope.
    private func registerThemeInputs() {
        access(keyPath: \.themePreset)
        access(keyPath: \.customIsDark)
        access(keyPath: \.appearanceMode)
        access(keyPath: \.accentTheme)
        access(keyPath: \.customPanelHex)
        access(keyPath: \.customScrollBgHex)
        access(keyPath: \.customCardSurfaceHex)
        access(keyPath: \.customCardBorderHex)
        access(keyPath: \.customHeaderHex)
        access(keyPath: \.customFooterHex)
        access(keyPath: \.customSidebarHex)
        access(keyPath: \.customScrollbarHex)
        access(keyPath: \.customTextPrimaryHex)
        access(keyPath: \.customTextSecondaryHex)
        access(keyPath: \.customAccentHex)
        access(keyPath: \.customSuccessHex)
        access(keyPath: \.customDangerHex)
        access(keyPath: \.hostColorSchemeIsDark)
        access(keyPath: \.storageRevision)
    }

    /// Hash of every input Theme.tokens consults. Read once per resolve, under
    /// observation tracking, so each input is registered for invalidation.
    /// accentColor derives from accentTheme, so accentTheme alone covers the accent path.
    private var tokenSignature: Int {
        var hasher = Hasher()
        hasher.combine(themePreset)
        hasher.combine(customIsDark)
        hasher.combine(appearanceMode)
        hasher.combine(accentTheme)
        hasher.combine(customPanelHex)
        hasher.combine(customScrollBgHex)
        hasher.combine(customCardSurfaceHex)
        hasher.combine(customCardBorderHex)
        hasher.combine(customHeaderHex)
        hasher.combine(customFooterHex)
        hasher.combine(customSidebarHex)
        hasher.combine(customScrollbarHex)
        hasher.combine(customTextPrimaryHex)
        hasher.combine(customTextSecondaryHex)
        hasher.combine(customAccentHex)
        hasher.combine(customSuccessHex)
        hasher.combine(customDangerHex)
        hasher.combine(hostColorSchemeIsDark)
        hasher.combine(Theme.appearanceEpoch)
        return hasher.finalize()
    }

    var accentColor: Color { accentTheme.color }
}
