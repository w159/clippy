import Foundation

/// Every action the single-clip context menu can offer. The view maps each case
/// to its button or helper; the model only decides what appears and where.
enum ClipContextMenuAction: Hashable {
    case paste, pasteAlternate, moveHere, edit, togglePin, categories
    case rename, externalEditor, extractText, showInTimeline
    case aiActions, findSimilar
    case quickLook, pasteStack, appendClipboard
    /// The system share menu.
    case share
    /// Copies the clip's link with its tracking parameters removed.
    case copyCleanLink
    /// "Transform" items plus "Save as snippet".
    case transform
    /// Translate / Describe Image / Suggest Category.
    case semantic
    case delete
}

/// One entry in a context-menu group: a plain action, or a one-level submenu.
enum ClipContextMenuItem: Equatable {
    case action(ClipContextMenuAction)
    case submenu(title: String, actions: [ClipContextMenuAction])
}

/// Inputs that decide which items the single-clip menu gets.
struct ClipContextMenuContext {
    var kind: ClipContentKind
    var isImageLike: Bool
    /// False in the History timeline with no query: there is nowhere to jump.
    var offersShowInTimeline: Bool
    var suggestionsEnabled: Bool
    var features: Set<ClipFeatureMenuItem>
    /// Sensitive clips get no Edit item, as on the cards.
    var isSensitive: Bool = false
    /// The clip is one web link carrying tracking parameters (`LinkCleaner.hasTracking`).
    var hasCleanLink: Bool = false
}

/// Pure model of the single-clip context menu. HIG context menus: no more than
/// about three groups, a small number of items, one level of submenu, and
/// destructive items last. Groups: frequent actions, a "More" submenu, Delete.
struct ClipContextMenuModel: Equatable {
    static let moreTitle = "More"
    /// Outside Finder the paste is a plain copy (Cmd+V), so the title must not promise a move everywhere.
    static let moveHereTitle = "Move Here (Finder Only)"

    let groups: [[ClipContextMenuItem]]

    /// Every action reachable in the menu, including those inside submenus.
    var allActions: [ClipContextMenuAction] {
        groups.flatMap { $0 }.flatMap { item -> [ClipContextMenuAction] in
            switch item {
            case .action(let action): return [action]
            case .submenu(_, let actions): return actions
            }
        }
    }

    init(_ context: ClipContextMenuContext) {
        let isText = context.kind == .text
        let features = context.features

        var primary: [ClipContextMenuItem] = [.action(.paste)]
        if isText { primary.append(.action(.pasteAlternate)) }
        if isText && context.hasCleanLink && !context.isSensitive { primary.append(.action(.copyCleanLink)) }
        if context.kind == .file { primary.append(.action(.moveHere)) }
        // Images get the same first-class actions as text: view, edit, extract the text.
        let opensImage = context.isImageLike && features.contains(.quickLook)
        if opensImage { primary.append(.action(.quickLook)) }
        if ClipEditPolicy.canEdit(kind: context.kind, isSensitive: context.isSensitive) { primary.append(.action(.edit)) }
        if opensImage { primary.append(.action(.extractText)) }
        primary.append(.action(.togglePin))
        primary.append(.action(.categories))
        if features.contains(.share) { primary.append(.action(.share)) }

        var more: [ClipContextMenuAction] = []
        if isText { more.append(.externalEditor) }
        more.append(.rename)
        if context.isImageLike && !opensImage { more.append(.extractText) }
        if context.offersShowInTimeline { more.append(.showInTimeline) }
        if isText {
            more.append(.aiActions)
            if context.suggestionsEnabled { more.append(.findSimilar) }
        }
        if features.contains(.quickLook) && !opensImage { more.append(.quickLook) }
        if features.contains(.pasteStack) { more.append(.pasteStack) }
        if features.contains(.appendClipboard) { more.append(.appendClipboard) }
        if features.contains(.transform) { more.append(.transform) }
        if features.contains(.translate) || features.contains(.describeImage) { more.append(.semantic) }

        var built: [[ClipContextMenuItem]] = [primary]
        if !more.isEmpty { built.append([.submenu(title: Self.moreTitle, actions: more)]) }
        built.append([.action(.delete)])
        groups = built
    }
}
