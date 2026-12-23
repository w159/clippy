import SwiftUI

/// Closure bundle shared by cards and rows for accessibility actions and menus.
struct ClipRowActions {
    var paste: () -> Void
    var pastePlain: () -> Void
    var togglePin: () -> Void
    var delete: () -> Void
    var beginRename: () -> Void
    /// Nil for clips that cannot be edited (files, sensitive clips).
    var edit: (() -> Void)?
    /// Opens the image in the user's image app. Nil unless the clip is image-like and not sensitive.
    var openImage: (() -> Void)?
    /// Nil unless the clip is image-like.
    var extractText: (() -> Void)?
    /// Nil unless similarity search is available.
    var findSimilar: (() -> Void)?
}

/// A11Y-01: one combined element per card or row, named actions instead of
/// separate buttons, and a label that never contains masked content. The selected state is added by
/// `ClipSelectionAccessibilityModifier`, so selecting a row does not rebuild its actions.
struct ClipAccessibilityModifier: ViewModifier {
    let model: ClipCardModel
    let actions: ClipRowActions

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .combine)
            .accessibilityLabel(model.accessibilityLabel)
            // The visual click only selects, so the hint is true only because the
            // default action below pastes. Keep the two together.
            .accessibilityHint("Activate to paste. Use actions for more.")
            .accessibilityAction(.default, actions.paste)
            .accessibilityActions {
                Button("Paste", action: actions.paste)
                Button("Paste as Plain Text", action: actions.pastePlain)
                Button(model.isPinned ? "Unpin" : "Pin", action: actions.togglePin)
                Button("Rename", action: actions.beginRename)
                if let open = actions.openImage { Button("Open Image", action: open) }
                if let edit = actions.edit { Button("Edit", action: edit) }
                if let extract = actions.extractText { Button("Extract Text", action: extract) }
                if let similar = actions.findSimilar { Button("Find Similar", action: similar) }
                Button("Delete", action: actions.delete)
            }
    }
}

/// The part of the contract that follows selection: the value ("selected, pinned") and the traits. With a
/// `rowState` it reads the row's live flag here, so only this modifier re-runs on a cursor move; without one it
/// uses the model's own flag (cards, which redraw on selection anyway).
struct ClipSelectionAccessibilityModifier: ViewModifier {
    let model: ClipCardModel
    let rowState: RowSelectionFlags?

    func body(content: Content) -> some View {
        let current = rowState.map { model.selected($0.isSelected) } ?? model
        content
            .accessibilityValue(current.accessibilityValue)
            .accessibilityAddTraits(current.isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

extension View {
    /// Applies the shared clip accessibility contract.
    func clipAccessibility(model: ClipCardModel, actions: ClipRowActions,
                           rowState: RowSelectionFlags? = nil) -> some View {
        modifier(ClipAccessibilityModifier(model: model, actions: actions))
            .modifier(ClipSelectionAccessibilityModifier(model: model, rowState: rowState))
    }
}
