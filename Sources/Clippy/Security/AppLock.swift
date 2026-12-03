import Foundation
import LocalAuthentication
import Observation

/// How one authentication attempt ended, with enough detail to tell the user why.
enum AppLockAuthResult: Equatable, Sendable {
    case success
    /// The user (or the system) dismissed the prompt.
    case cancelled
    /// Authentication cannot work on this Mac (for example no password set); carries the explanation.
    case unavailable(String)
    /// The attempt ran and failed; carries the explanation.
    case failed(String)

    /// User-facing reason for anything but success.
    var failureMessage: String? {
        switch self {
        case .success: return nil
        case .cancelled: return "Authentication was cancelled."
        case .unavailable(let message), .failed(let message): return message
        }
    }
}

/// Verifies the user's identity. The production implementation uses LAContext
/// (Touch ID with password fallback); tests inject a fake.
protocol AppLockAuthenticator {
    /// Calls `completion(true)` when the user authenticated. Never called with
    /// content; `reason` is the prompt shown by the system.
    @MainActor
    func authenticate(reason: String, completion: @escaping @MainActor (Bool) -> Void)

    /// Like `authenticate`, but says why an attempt did not succeed.
    @MainActor
    func authenticateWithResult(reason: String, completion: @escaping @MainActor (AppLockAuthResult) -> Void)
}

extension AppLockAuthenticator {
    /// Authenticators that only know pass/fail report a generic failure.
    @MainActor
    func authenticateWithResult(reason: String, completion: @escaping @MainActor (AppLockAuthResult) -> Void) {
        authenticate(reason: reason) { success in
            completion(success ? .success : .failed("Authentication failed or was cancelled."))
        }
    }
}

/// LocalAuthentication-backed authenticator: biometrics, falling back to the
/// account password.
struct LocalAuthenticator: AppLockAuthenticator {
    static let noPasscodeMessage = "This Mac has no login password or passcode set, so Clippy cannot verify you. "
        + "Set one in System Settings, then try again."

    @MainActor
    func authenticate(reason: String, completion: @escaping @MainActor (Bool) -> Void) {
        authenticateWithResult(reason: reason) { completion($0 == .success) }
    }

    @MainActor
    func authenticateWithResult(reason: String, completion: @escaping @MainActor (AppLockAuthResult) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode set means there is nothing to authenticate against; stay locked
            // rather than failing open, and say why instead of "failed or cancelled".
            completion(Self.failure(for: error))
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
            let result: AppLockAuthResult = success ? .success : Self.failure(for: error)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    /// Why authentication cannot run at all right now, or nil when it can.
    static func unavailableReason() -> String? {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) { return nil }
        return failure(for: error).failureMessage
    }

    /// Maps a LocalAuthentication error to a result the user can act on.
    static func failure(for error: Error?) -> AppLockAuthResult {
        guard let error else { return .failed("Authentication failed.") }
        let nsError = error as NSError
        guard nsError.domain == LAError.errorDomain, let code = LAError.Code(rawValue: nsError.code) else {
            return .failed("Authentication failed: \(nsError.localizedDescription)")
        }
        switch code {
        case .passcodeNotSet:
            return .unavailable(noPasscodeMessage)
        case .userCancel, .systemCancel, .appCancel:
            return .cancelled
        case .biometryLockout:
            return .failed("Touch ID is locked after too many attempts. Enter your login password instead.")
        default:
            return .failed("Authentication failed: \(nsError.localizedDescription)")
        }
    }
}

/// Optional app lock (SEC-06): the panel shows a lock view instead of history
/// while locked. Locks after `idleMinutes` without activity and whenever the
/// panel is opened while already locked. Main-thread only (UI state), like
/// the other observable settings objects.
@MainActor
@Observable
final class AppLock {

    static let shared = AppLock()

    /// True while history must not be shown. Starts locked when the feature is on.
    private(set) var isLocked: Bool
    /// True while a system authentication prompt is up.
    private(set) var isAuthenticating = false
    /// Set when the last attempt failed or was cancelled.
    private(set) var lastAttemptFailed = false
    /// Why the last attempt failed (for example no password set); nil when it passed or none was made.
    private(set) var lastFailureMessage: String?

    private let preferences: AppLockPreferences
    private let authenticator: AppLockAuthenticator
    private let audit: AuditLog
    private let now: () -> Date
    @ObservationIgnored private var lastActivity: Date
    @ObservationIgnored private var timer: Timer?
    /// The enabled state seen by the last `preferencesChanged()`, to spot the off-to-on transition.
    @ObservationIgnored private var wasEnabled: Bool

    init(preferences: AppLockPreferences = AppLockPreferences(),
         authenticator: AppLockAuthenticator = LocalAuthenticator(),
         audit: AuditLog = .shared,
         now: @escaping () -> Date = Date.init) {
        self.preferences = preferences
        self.audit = audit
        self.authenticator = authenticator
        self.now = now
        self.lastActivity = now()
        self.isLocked = preferences.isEnabled
        self.wasEnabled = preferences.isEnabled
    }

    /// Whether the feature is turned on.
    var isEnabled: Bool { preferences.isEnabled }

    /// Call whenever the panel opens. Applies the idle rule, then reports whether
    /// the panel content must be replaced by the lock view.
    @discardableResult
    func panelWillShow() -> Bool {
        guard preferences.isEnabled else { isLocked = false; return false }
        lockIfIdle()
        return isLocked
    }

    /// Record user activity (resets the idle countdown).
    func noteActivity() { lastActivity = now() }

    /// Locks when the idle limit has elapsed since the last activity.
    func lockIfIdle() {
        guard preferences.isEnabled, !isLocked else { return }
        if now().timeIntervalSince(lastActivity) >= TimeInterval(preferences.idleMinutes * 60) {
            lock()
        }
    }

    /// Locks immediately (also used when the feature is enabled).
    func lock() {
        guard preferences.isEnabled else { return }
        isLocked = true
        lastAttemptFailed = false
        lastFailureMessage = nil
    }

    /// Prompts for authentication; unlocks on success. Re-entrant calls while a
    /// prompt is up are ignored.
    func unlock(reason: String = "Unlock Clippy to view your clipboard history") {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        authenticator.authenticateWithResult(reason: reason) { [weak self] result in
            guard let self else { return }
            self.isAuthenticating = false
            if result == .success {
                self.isLocked = false
                self.lastAttemptFailed = false
                self.lastFailureMessage = nil
                self.lastActivity = self.now()
                self.audit.record(actor: "user", action: "app_lock.unlock", detail: "", clipIDs: [])
            } else {
                self.lastAttemptFailed = true
                // Keep the reason (no passcode, lockout, cancel) so the lock view can show it.
                self.lastFailureMessage = result.failureMessage
            }
        }
    }

    /// Re-reads the preference (call after Settings toggles it).
    func preferencesChanged() {
        let enabled = preferences.isEnabled
        if enabled {
            // Turning the feature on locks right away, as `lock()` documents; idle edits while on do not.
            if !wasEnabled {
                lastActivity = now()
                lock()
            }
            if timer == nil { startTimer() }
        } else {
            isLocked = false
            timer?.invalidate(); timer = nil
        }
        wasEnabled = enabled
    }

    /// Starts the once-a-minute idle check. Safe to call more than once.
    func start() {
        preferencesChanged()
        if preferences.isEnabled && timer == nil { startTimer() }
    }

    /// Stops the idle timer (app shutdown). Does not change the locked state.
    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.lockIfIdle() }
        }
    }
}
