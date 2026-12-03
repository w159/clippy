import SwiftUI

// State a keystroke or a layout pass writes while `ClipListView.body` must not re-run. A `@State` write
// re-evaluates the owning view's body, so these live in reference models that only the small hosts below read.

/// Selection inside the search field, for Cmd+A routing (KEY-05). The text field writes it on every
/// keystroke (the caret moves), so it is not `@State` on `ClipListView`.
@MainActor
@Observable
final class SearchFieldModel {
    var selection: TextSelection?
}

/// Measured size of the clip list. The list reports it from layout, which changes when the chip row appears
/// under the first typed character; as `@State` on `ClipListView` that write re-ran the panel body.
@MainActor
@Observable
final class ListMetricsModel {
    /// Live height of the clip list, used to size Page Up / Page Down. Only handlers read it.
    @ObservationIgnored var height: CGFloat = 0
    /// Live width of the clip list: caps the user's column choice and picks the footer hints. Written only when
    /// it changes; the footer host and key handlers read it.
    var width: CGFloat = 0
}

/// Evaluates `content` in its own body. Whatever `content` reads from an observable (the live search text,
/// the warnings, the chips) invalidates only this host, never the view that built it. Same shape as
/// `CursorCountHost`.
struct LiveQueryHost<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View { content() }
}

/// Runs `onChange` when the live search text changes. Attached as a background so the panel body does not
/// read `store.query` (an `.onChange(of: store.query)` on the panel would).
struct QueryChangeObserver: View {
    let store: ClipStore
    let onChange: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: store.query) { _, _ in onChange() }
    }
}

/// Scrolls the list back to the top when the live search text changes (KEY-01). A background of the
/// `ScrollView`, so the list builder does not read `store.query`.
struct QueryScrollObserver: View {
    let store: ClipStore
    let proxy: ScrollViewProxy

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: store.query) { _, _ in proxy.scrollTo(ClipListView.topAnchorID, anchor: .top) }
    }
}
