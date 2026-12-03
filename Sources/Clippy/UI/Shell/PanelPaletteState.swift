import Foundation

/// The open command palette registers how to close it, so the panel can route Escape to it whatever has
/// focus (including nothing, when the palette's field never took focus).
@MainActor
final class PanelPaletteState {
    static let shared = PanelPaletteState()

    private var current: (token: UUID, dismiss: () -> Void)?

    init() {}

    /// Stores how to close the open palette and returns the token that unregisters it.
    func register(_ dismiss: @escaping () -> Void) -> UUID {
        let token = UUID()
        current = (token, dismiss)
        return token
    }

    /// Clears the registration only if it is still the one `token` made, so a late disappear of an old
    /// palette cannot drop a newer one.
    func unregister(_ token: UUID) {
        if current?.token == token { current = nil }
    }

    var isOpen: Bool { current != nil }

    /// Closes the open palette and drops its registration (so a palette whose view was torn down without
    /// disappearing can swallow at most one Escape); false when none is open.
    @discardableResult
    func dismissIfOpen() -> Bool {
        guard let open = current else { return false }
        current = nil
        open.dismiss()
        return true
    }
}
