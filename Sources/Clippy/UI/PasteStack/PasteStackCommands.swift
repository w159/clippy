import AppKit
import SwiftUI

/// Why a merge did nothing. Messages never carry clip content.
enum ClipMergeRefusal: Equatable {
    /// Fewer than two clips were selected.
    case fewerThanTwo
    /// Sensitive clips are never merged and fewer than two others remained.
    case sensitive
    /// None of the remaining clips has text to merge.
    case noText
}

/// Result of "Merge with Selection" (typed so callers can tell a refusal from a failure).
enum ClipMergeOutcome: Equatable {
    /// A new clip was saved; `skippedSensitive` clips were left out of it.
    case merged(clipID: Int64, skippedSensitive: Int)
    case refused(ClipMergeRefusal)
    /// Saving the merged clip failed.
    case failed

    /// What to tell the user; nil for a clean merge.
    var note: PanelStatusNote? {
        switch self {
        case .merged(_, let skipped):
            guard skipped > 0 else { return nil }
            let noun = skipped == 1 ? "sensitive clip was" : "sensitive clips were"
            return PanelStatusNote(message: "Merged. \(skipped) \(noun) left out.", severity: .warning)
        case .refused(.fewerThanTwo):
            return PanelStatusNote(message: "Select at least two clips to merge.", severity: .warning)
        case .refused(.sensitive):
            return PanelStatusNote(
                message: "Nothing merged: sensitive clips are never merged, and fewer than two other clips were selected.",
                severity: .warning)
        case .refused(.noText):
            return PanelStatusNote(message: "Nothing merged: only text clips can be merged.", severity: .warning)
        case .failed:
            return PanelStatusNote(message: "Merge failed: Clippy could not save the merged clip.", severity: .danger)
        }
    }
}

/// Why appending the clipboard to a clip did nothing.
enum ClipAppendRefusal: Equatable {
    /// The target clip is sensitive.
    case sensitiveClip
    /// The target clip is an image or file.
    case notTextClip
    /// The target clip has no stored identity to update.
    case unsaved
    /// The clipboard holds no text.
    case clipboardNotText
    /// The clipboard text is only whitespace.
    case clipboardBlank
    /// The clipboard text looks sensitive.
    case sensitiveClipboard
}

/// Result of "Append Clipboard to Clip".
enum ClipAppendOutcome: Equatable {
    case appended
    case refused(ClipAppendRefusal)
    /// Updating the clip failed.
    case failed

    /// What to tell the user; nil when the append worked.
    var note: PanelStatusNote? {
        switch self {
        case .appended:
            return nil
        case .refused(.sensitiveClip):
            return PanelStatusNote(message: "Nothing appended: this clip is sensitive.", severity: .warning)
        case .refused(.notTextClip):
            return PanelStatusNote(message: "Nothing appended: only text clips can have text added.", severity: .warning)
        case .refused(.unsaved):
            return PanelStatusNote(message: "Nothing appended: this clip is not saved yet.", severity: .warning)
        case .refused(.clipboardNotText):
            return PanelStatusNote(message: "Nothing appended: the clipboard has no text.", severity: .warning)
        case .refused(.clipboardBlank):
            return PanelStatusNote(message: "Nothing appended: the clipboard text is blank.", severity: .warning)
        case .refused(.sensitiveClipboard):
            return PanelStatusNote(message: "Nothing appended: the clipboard text looks sensitive.", severity: .warning)
        case .failed:
            return PanelStatusNote(message: "Append failed: Clippy could not update the clip.", severity: .danger)
        }
    }
}

/// Merge / append actions over selected clips (FEAT-13). Sensitive clips are
/// always excluded.
enum ClipMergeActions {
    /// Text clips from `clips` that are not sensitive.
    static func eligible(_ clips: [Clip], isSensitive: (Clip) -> Bool = { SensitiveContent.isSensitive(clip: $0) }) -> [Clip] {
        clips.filter { !isSensitive($0) }
    }

    /// Merges `clips` and reports the outcome. `save` stores the merged text and returns the new clip's id.
    static func merge(_ clips: [Clip], separator: MergeSeparator,
                      isSensitive: (Clip) -> Bool = { SensitiveContent.isSensitive(clip: $0) },
                      save: (String) throws -> Int64) -> ClipMergeOutcome {
        guard clips.count > 1 else { return .refused(.fewerThanTwo) }
        let allowed = eligible(clips, isSensitive: isSensitive)
        guard allowed.count > 1 else { return .refused(.sensitive) }
        guard let text = ClipMerge.mergedText(allowed, separator: separator.text) else { return .refused(.noText) }
        do {
            let id = try save(text)
            return .merged(clipID: id, skippedSensitive: clips.count - allowed.count)
        } catch {
            ClippyLog.error("Merge could not be saved: \(error)", category: ClippyLog.storage)
            return .failed
        }
    }

    /// Saves the merge of the eligible clips as a new clip. Refusals and failures
    /// are shown on the panel banner (they used to be swallowed by `try?`).
    @discardableResult
    static func mergeSelected(_ clips: [Clip], separator: MergeSeparator = AppendPreferences.mergeSeparator,
                              database: ClipDatabase, center: NotificationCenter = .default) -> ClipMergeOutcome {
        let outcome = merge(clips, separator: separator) { text in
            try database.insertTextClip(text, sourceAppName: "Clippy Merge")
        }
        if let note = outcome.note { PanelStatusMessages.post(note, center: center) }
        return outcome
    }

    /// Appends `clipboardText` to `clip`; `save(clipID, newText)` writes the result.
    static func append(_ clipboardText: String?, to clip: Clip, separator: MergeSeparator = AppendPreferences.separator,
                       isSensitive: (Clip) -> Bool = { SensitiveContent.isSensitive(clip: $0) },
                       isSensitiveText: (String) -> Bool = { SensitiveContent.isSensitive(text: $0) },
                       save: (Int64, String) throws -> Void) -> ClipAppendOutcome {
        guard !isSensitive(clip) else { return .refused(.sensitiveClip) }
        guard clip.contentKind == .text else { return .refused(.notTextClip) }
        guard let id = clip.id else { return .refused(.unsaved) }
        guard let text = clipboardText else { return .refused(.clipboardNotText) }
        guard !isSensitiveText(text) else { return .refused(.sensitiveClipboard) }
        guard text.contains(where: { !$0.isWhitespace }) else { return .refused(.clipboardBlank) }
        do {
            try save(id, clip.contentText + separator.text + text)
            return .appended
        } catch {
            ClippyLog.error("Append could not be saved: \(error)", category: ClippyLog.storage)
            return .failed
        }
    }

    /// Appends the clipboard's current text to `clip`. Refusals (sensitive, non-text, blank)
    /// and database errors are shown on the panel banner instead of being swallowed.
    @discardableResult
    static func appendClipboard(to clip: Clip, database: ClipDatabase, pasteboard: NSPasteboard = .general,
                                separator: MergeSeparator = AppendPreferences.separator,
                                center: NotificationCenter = .default) -> ClipAppendOutcome {
        let outcome = append(pasteboard.string(forType: .string), to: clip, separator: separator) { id, newText in
            try database.updateClipText(id: id, newText: newText)
        }
        if let note = outcome.note { PanelStatusMessages.post(note, center: center) }
        return outcome
    }
}

/// Palette commands and context-menu items for the paste stack and merge.
enum PasteStackCommands {
    /// Palette commands. `selectedClips` supplies the panel's current selection.
    @MainActor
    static func make(controller: PasteStackController = .shared, selectedClips: @escaping () -> [Clip],
                     database: @escaping () -> ClipDatabase) -> [ClosurePaletteCommand] {
        let stack = controller.stack
        let selection = selectedClips()
        return [
            ClosurePaletteCommand(id: "paste-stack-toggle", title: stack.isCollecting ? "Stop collecting paste stack" : "Start collecting paste stack",
                                  symbol: "square.stack.3d.down.right", keywords: ["queue", "sequential", "collect"]) {
                NotificationCenter.default.post(name: .clippyPasteStackToggle, object: nil)
            },
            ClosurePaletteCommand(id: "paste-stack-next", title: "Paste next from stack", subtitle: "\(stack.count) queued",
                                  symbol: "arrow.down.doc", keywords: ["queue", "sequential"], isEnabled: stack.count > 0) {
                controller.pasteNext()
            },
            ClosurePaletteCommand(id: "paste-stack-clear", title: "Clear paste stack", symbol: "trash",
                                  isEnabled: stack.count > 0) { stack.clear() },
            ClosurePaletteCommand(id: "merge-selected", title: "Merge selected clips", symbol: "arrow.triangle.merge",
                                  keywords: ["combine", "join"], isEnabled: selection.count > 1) {
                ClipMergeActions.mergeSelected(selection, database: database())
            },
            ClosurePaletteCommand(id: "append-clipboard", title: "Append clipboard to selected clip", symbol: "text.append",
                                  keywords: ["add"], isEnabled: selection.count == 1) {
                if let clip = selection.first { ClipMergeActions.appendClipboard(to: clip, database: database()) }
            }
        ]
    }
}

/// Context-menu items: "Add to Paste Stack" and "Merge with Selection".
@MainActor @ViewBuilder
func pasteStackMenuItems(for clip: Clip, selection: [Clip], database: ClipDatabase,
                         controller: PasteStackController = .shared) -> some View {
    Button("Add to Paste Stack") { controller.add(clip) }
    let others = selection.filter { $0.id != clip.id }
    Button("Merge with Selection") { ClipMergeActions.mergeSelected([clip] + others, database: database) }
        .disabled(others.isEmpty)
}
