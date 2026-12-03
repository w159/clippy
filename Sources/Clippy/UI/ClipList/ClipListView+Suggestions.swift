import SwiftUI
import AppKit

// Suggestions pane wiring for `ClipListView` (selection == .suggestions).

extension ClipListView {
    /// Ids of the current suggestions, observed so dismissing or replacing them re-clamps the cursor.
    var suggestionClipIDs: [Int64?] { store.suggestions.map { $0.clip.id } }

    /// Smart Suggestions pane: hero header, then either a state view or the
    /// ranked clips as cards wrapped in reason chips, keycaps 1-9 and a row menu.
    var suggestionsPane: some View {
        SuggestionsPaneHost(store: store, onOpenSettings: onOpenSettings) { feedback in
            suggestionsList(feedback: feedback)
        }
    }

    private func suggestionsList(feedback: SuggestionFeedbackModel) -> some View {
        let suggestions = store.suggestions
        let metadata = cardMetadata(for: suggestions.map(\.clip))
        let rowEnv = RowEnvironment(settings: settings, density: GridPreferences.shared.density)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                        SuggestionRowChrome(
                            suggestion: suggestion, index: index,
                            card: card(for: suggestion.clip, at: index, metadata: metadata, env: rowEnv),
                            onPaste: { plain in onPaste(suggestion.clip, plain) },
                            onFeedback: { feedback.dismiss($0, clip: suggestion.clip, store: store) },
                            onFindSimilar: { showSimilarClips(to: suggestion.clip) })
                    }
                }
                .padding(10)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focusTarget, equals: .list)
            .onKeyPress(phases: [.down, .repeat]) { press in handleKey(press, from: .list) }
            // The commit sets the anchor that feeds handleClipsChanged (without it the History pane's stale
            // anchor snapped the cursor to row 0 on every pulse); the host only scrolls.
            .background { CursorScrollObserver(cursor: cursor, proxy: proxy) }
        }
    }
}
