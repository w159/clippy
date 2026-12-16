import SwiftUI
import AppKit

// Context-menu content for `ClipListView`: the single-clip and batch menus,
// the AI action items, and the categories submenu.

extension ClipListView {
    // MARK: - AI actions

    /// The AI menu body, shared between the context-menu "AI" section and the
    /// clip card's hover sparkles menu so both dispatch through the same paths.
    @ViewBuilder
    func aiMenuItems(for clip: Clip) -> some View {
        let actions = AIActionStore.shared.actions
        ForEach(actions) { action in
            Button {
                runAIAction(action, on: clip)
            } label: {
                // Use ActionIconView so emoji/appLogo icons render correctly.
                // SwiftUI menus accept any label content, not just Label().
                HStack {
                    ActionIconView(kind: action.iconKind, value: action.symbolName)
                    Text(action.name)
                }
            }
        }
        if actions.isEmpty {
            Text("No actions configured.")
        }
        Divider()
        Button("Open AI Assistant") { openAssistant(with: clip) }
    }

    func categoriesMenu(for clip: Clip) -> some View {
        Menu {
            ForEach(store.categories) { category in
                let categoryID = category.id ?? -1
                let isMember = store.categoryIDs(for: clip).contains(categoryID)
                Button {
                    if isMember {
                        // Tapping a member category removes the clip from it.
                        store.setClip(clip, inCategory: categoryID, false)
                    } else if let clipID = clip.id {
                        // Filing routes through fileClip so single-membership mode
                        // clears the other categories; multiple-mode stays additive.
                        store.fileClip(id: clipID, intoCategory: categoryID)
                    }
                } label: {
                    if isMember {
                        Label(category.name, systemImage: "checkmark")
                    } else {
                        Text(category.name)
                    }
                }
            }
            Divider()
            Button("New Category\u{2026}") { categoryCreationClip = clip }
        } label: {
            Label("Categories", systemImage: "folder.badge.plus")
        }
    }

    /// Context menu for a card: batch actions when 2+ clips are selected,
    /// otherwise the single-clip menu.
    @ViewBuilder
    func cardContextMenu(for clip: Clip, selection: Set<Int64>) -> some View {
        if ContextMenuScope.resolve(clickedID: clip.id, multiSelection: selection) == .batch {
            batchContextMenu(count: selection.count)
        } else {
            singleClipContextMenu(for: clip)
        }
    }

    /// Batch variants act on the whole multi-selection.
    @ViewBuilder
    func batchContextMenu(count: Int) -> some View {
        Button("Paste \(count) in Order") { onPasteMany(actionableClips, false, settings.pastePlainTextByDefault) }
        Button("Paste \(count) as One") { onPasteMany(actionableClips, true, settings.pastePlainTextByDefault) }
        Menu(BatchCategoryMenuLabel.title(count: actionableClips.count, allowsMultipleCategories: settings.allowMultipleCategories)) {
            ForEach(store.categories) { cat in
                Button(cat.name) {
                    for clip in actionableClips { if let id = clip.id, let cid = cat.id { store.fileClip(id: id, intoCategory: cid) } }
                    setMultiSelection([])
                }
            }
        }
        batchFeatureMenuItems()
        if let activeCategoryID = activeCategoryID {
            Button("Remove \(count) from Category") {
                for clip in actionableClips { store.setClip(clip, inCategory: activeCategoryID, false) }
                setMultiSelection([])
            }
        }
        if settings.aiEnabled {
            Button("Generate \(count) Titles") { runBatchAITitles() }
        }
        Divider()
        Button("Delete \(count) Clips", role: .destructive) { requestBatchDelete() }
    }

    /// Menu for a single clip. HIG context menus: about three groups, one level
    /// of submenu, destructive last. The structure comes from
    /// `ClipContextMenuModel`: frequent actions, a "More" submenu, then Delete.
    @ViewBuilder
    func singleClipContextMenu(for clip: Clip) -> some View {
        let model = ClipContextMenuModel(ClipContextMenuContext(
            kind: clip.contentKind,
            isImageLike: clip.isImageLike,
            // KEY-10: already in the History timeline (no query) there is nowhere to jump.
            offersShowInTimeline: !(selection == .history && store.completedQuery.isEmpty),
            suggestionsEnabled: settings.suggestionsEnabled,
            features: ClipFeatureMenuPolicy.items(for: clip),
            // Cards hide Edit for sensitive clips; the menu must agree.
            isSensitive: CardSensitivity.isSensitive(clip),
            hasCleanLink: clip.contentKind == .text && LinkCleaner.hasTracking(clip.contentText)))
        ForEach(Array(model.groups.enumerated()), id: \.offset) { index, group in
            if index > 0 { Divider() }
            ForEach(Array(group.enumerated()), id: \.offset) { _, item in
                switch item {
                case .action(let action):
                    contextMenuButton(action, for: clip)
                case .submenu(let title, let actions):
                    Menu(title) {
                        ForEach(actions, id: \.self) { action in contextMenuButton(action, for: clip) }
                    }
                }
            }
        }
    }

    /// Renders one model action. Items inside the "More" submenu stay flat
    /// (Sections, not nested Menus) so the menu never goes deeper than one level.
    @ViewBuilder
    func contextMenuButton(_ action: ClipContextMenuAction, for clip: Clip) -> some View {
        let pasteMenu = PasteMenuPolicy.items(defaultPlain: settings.pastePlainTextByDefault)
        switch action {
        case .paste:
            Button { onPaste(clip, pasteMenu.primaryPlain) } label: { Label("Paste", systemImage: "arrow.down.doc") }
        case .pasteAlternate:
            Button { onPaste(clip, pasteMenu.alternate.plain) } label: { Label(pasteMenu.alternate.title, systemImage: "textformat") }
        case .moveHere:
            Button { onPasteFile(clip, true) } label: { Label(ClipContextMenuModel.moveHereTitle, systemImage: "folder") }
        case .edit:
            Button { onEdit(clip) } label: { Label("Edit\u{2026}", systemImage: "pencil") }
        case .externalEditor:
            Button {
                ExternalEditorService.shared.edit(clip: clip, store: store)
            } label: { Label(ExternalEditorService.shared.menuTitle, systemImage: "square.and.pencil") }
        case .rename:
            Button { beginRename(of: clip.id) } label: { Label("Rename\u{2026}", systemImage: "character.cursor.ibeam") }
        case .extractText:
            Button { runOCR(on: clip) } label: { Label("Extract Text", systemImage: "text.viewfinder") }
        case .togglePin:
            Button { store.togglePin(clip) } label: {
                Label(store.isPinned(clip) ? "Unpin" : "Pin", systemImage: store.isPinned(clip) ? "pin.slash" : "pin")
            }
        case .categories:
            categoriesMenu(for: clip)
        case .showInTimeline:
            Button { revealInTimeline(clip) } label: { Label("Show in Timeline", systemImage: "clock.arrow.circlepath") }
        case .aiActions:
            Divider()
            if settings.aiEnabled {
                SwiftUI.Section("AI") { aiMenuItems(for: clip) }
            } else {
                // A dead-end text row gave no way forward; offer the fix instead.
                Button("Set Up AI in Settings\u{2026}", action: onOpenSettings)
            }
        case .findSimilar:
            Button { showSimilarClips(to: clip) } label: { Label("Find Similar Clips", systemImage: "sparkle.magnifyingglass") }
        case .quickLook:
            if !clip.isImageLike { Divider() }
            Button { QuickLookController.shared.toggle(for: clip) } label: {
                clip.isImageLike ? Label("Open Image", systemImage: "photo") : Label("Quick Look", systemImage: "eye")
            }
        case .pasteStack:
            pasteStackMenuItems(for: clip, selection: actionableClips, database: store.database)
        case .appendClipboard:
            Button("Append Clipboard to Clip") { ClipMergeActions.appendClipboard(to: clip, database: store.database) }
        case .transform:
            SnippetTransformIntegration.menuItems(
                for: clip, openPicker: presentTransform, quick: quickTransform, saveAsSnippet: saveAsSnippet)
        case .semantic:
            SemanticIntegration.menuItems(
                for: clip, translate: { features.translateClip = clip }, describe: { features.describeClip = clip },
                suggestCategory: { requestAutoFile(clip) })
        case .share:
            if let item = ClipShareItem.make(clip: clip, mediaURL: store.imageURL(for: clip)) {
                ClipShareMenuItem(item: item)
            }
        case .copyCleanLink:
            if let cleaned = LinkCleaner.cleaned(clip.contentText) {
                Button {
                    store.copyOwnText(cleaned)
                    showStatusBanner("Copied the link without tracking.", severity: .success)
                } label: { Label("Copy Link Without Tracking", systemImage: "link.badge.plus") }
            }
        case .delete:
            Button(role: .destructive) { requestDelete(clip) } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
