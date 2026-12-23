import SwiftUI

/// Metadata rows for the preview column, derived purely from the clip.
struct ClipPreviewMetadata: Equatable {
    /// Label/value rows in display order.
    var rows: [(label: String, value: String)]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rows.count == rhs.rows.count && zip(lhs.rows, rhs.rows).allSatisfy { $0 == $1 }
    }

    /// Builds rows: kind, source app, time, size, dimensions, OCR match. Sensitive clips expose kind and time only.
    static func make(for clip: Clip, item: ClipPreviewItem, query: String = "", now: Date = Date(),
                     sensitive: Bool, kindLabel: String? = nil) -> ClipPreviewMetadata {
        var rows: [(String, String)] = [("Kind", kindLabel ?? item.kindLabel)]
        if !sensitive, let app = clip.sourceAppName { rows.append(("Source", app)) }
        rows.append(("Copied", clip.createdAt.formatted(.relative(presentation: .named, unitsStyle: .wide))))
        guard !sensitive else { return ClipPreviewMetadata(rows: rows) }
        if let bytes = clip.byteSize { rows.append(("Size", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))) }
        if let width = clip.pixelWidth, let height = clip.pixelHeight { rows.append(("Dimensions", "\(width)\u{00D7}\(height)")) }
        let needle = query.trimmingCharacters(in: .whitespaces)
        if !needle.isEmpty, let ocr = clip.ocrText, ocr.localizedCaseInsensitiveContains(needle) {
            rows.append(("OCR match", "Matches \u{201C}\(needle)\u{201D} in recognised text"))
        }
        return ClipPreviewMetadata(rows: rows)
    }
}

/// Single-entry memo for the preview column's derived values, keyed by the clip's id and the fields
/// the preview reads (a change stamp), the search query and sensitivity.
final class PreviewDetailCache {
    struct Key: Equatable {
        let id: Int64?
        let createdAt: Date
        /// Cheap content stamp (hash, not the SHA-256 `Clip.contentKey`, which is too slow per key press).
        let textStamp: Int
        let pixelWidth: Int?
        let pixelHeight: Int?
        let userTitle: String?
        let sourceAppName: String?
        let byteSize: Int?
        let mediaFilename: String?
        let filePath: String?
        let ocrCount: Int?
        let query: String
        let sensitive: Bool

        init(clip: Clip, query: String, sensitive: Bool) {
            id = clip.id
            createdAt = clip.createdAt
            textStamp = clip.contentText.hashValue
            pixelWidth = clip.pixelWidth
            pixelHeight = clip.pixelHeight
            userTitle = clip.userTitle
            sourceAppName = clip.sourceAppName
            byteSize = clip.byteSize
            mediaFilename = clip.mediaFilename
            filePath = clip.filePath
            ocrCount = clip.ocrText?.count
            self.query = query
            self.sensitive = sensitive
        }
    }

    struct Entry {
        let item: ClipPreviewItem
        let visual: ClipVisualKind?
        let meta: ClipPreviewMetadata
    }

    private var key: Key?
    private var cached: Entry?

    func entry(for key: Key) -> Entry? { self.key == key ? cached : nil }

    func store(_ entry: Entry, for key: Key) {
        self.key = key
        cached = entry
    }
}

/// Whether the inspector is scrolled away from its top. A plain class: writing it is not a state change.
@MainActor
final class InspectorScrollState {
    var isScrolled = false
}

/// When the inspector's text can be selected: from the moment the pointer enters it. SwiftUI backs each selectable
/// `Text` with an AppKit view of its own and lays the text out a second time for it, which every arrow press paid
/// for the content and each Details row, though only a pointer can select. A selection stays after the pointer
/// leaves, until the next clip.
struct InspectorTextSelection: Equatable {
    private(set) var isEnabled = false
    private var isPointerInside = false

    mutating func pointer(inside: Bool) {
        isPointerInside = inside
        if inside { isEnabled = true }
    }

    mutating func clipChanged() {
        if isEnabled, !isPointerInside { isEnabled = false }
    }
}

extension View {
    /// `textSelection(.enabled)` only while `isOn`.
    @ViewBuilder func selectable(_ isOn: Bool) -> some View {
        if isOn { textSelection(.enabled) } else { self }
    }
}

/// Optional right-hand preview column (LAY-11). Show it with
/// `PreviewColumnPreferences.isVisible(panelWidth:enabled:)`; the width is user-resizable and persisted.
struct ClipPreviewColumn: View {
    @Environment(\.clippyTokens) private var tokens
    let clip: Clip?
    var query: String = ""
    /// Called for the "Quick Look" action.
    var onQuickLook: (() -> Void)?
    /// Called for the "Paste" action.
    var onPaste: (() -> Void)?
    /// Writes text to the clipboard as the panel's own write (smart actions that copy).
    var onCopy: ((String) -> Void)?
    @State private var width = PreviewColumnPreferences.width()
    @State private var dragStartWidth: CGFloat?
    /// Item, kind tile and metadata of the last clip shown; a cursor move re-evaluates this body
    /// but the same clip needs no re-classification. A reference type, so filling it is not a state write.
    @State private var detailCache = PreviewDetailCache()
    /// What the Share button shares; one box for the column's lifetime (see `ClipShareBox`).
    @State private var shareBox = ClipShareBox()
    /// Whether the user scrolled the column; a new clip scrolls back to the top only then.
    @State private var scrollState = InspectorScrollState()
    /// Whether the column's text is selectable right now.
    @State private var textSelection = InspectorTextSelection()

    /// Anchor at the top of the preview scroll content; a new clip scrolls back to it.
    static let topAnchorID = "clippy.preview.top"

    var body: some View {
        HStack(spacing: 0) {
            resizeHandle
            content
                .frame(width: width)
                .background(tokens.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .layoutProbe("detail")
        }
        .padding(.trailing, 8)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var content: some View {
        if let clip {
            // One subtree for every clip, updated in place: no per-move `.id` teardown or cross-fade.
            detail(for: clip)
        } else {
            ContentUnavailableView {
                Label { Text("No Clip Selected").foregroundStyle(.primary) } icon: { Image(systemName: "doc.on.clipboard") }
            } description: {
                Text("Select a clip to preview it here.").foregroundStyle(.secondary)
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detail(for clip: Clip) -> some View {
        let sensitive = CardSensitivity.isSensitive(clip)
        let key = PreviewDetailCache.Key(clip: clip, query: query, sensitive: sensitive)
        let built: PreviewDetailCache.Entry
        if let hit = detailCache.entry(for: key) {
            built = hit
        } else {
            let item = ClipPreviewProvider.item(for: clip, isSensitive: { _ in sensitive })
            let visual: ClipVisualKind? = sensitive ? nil : ClipPreviewProvider.visual(for: clip)
            let meta = ClipPreviewMetadata.make(for: clip, item: item, query: query, sensitive: sensitive, kindLabel: visual?.label)
            built = PreviewDetailCache.Entry(item: item, visual: visual, meta: meta)
            detailCache.store(built, for: key)
        }
        let item = built.item, visual = built.visual, meta = built.meta
        let space = tokens.metrics.space
        // One scrolling column (header, content, actions, details) over a fixed button bar, as in Finder's
        // inspector: the content takes the height it needs instead of an empty box that fills the column.
        return VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: space.three) {
                        header(for: clip, item: item, visual: visual)
                            .id(Self.topAnchorID)
                        contentCard(item: item)
                        // Actions sit above Details: what you can do with a clip matters more than its metadata,
                        // and a short clip's actions then show without scrolling.
                        // One stack with no spacing: a clip with no actions leaves no empty gap above Details;
                        // the section adds its own bottom spacing only when it shows rows.
                        VStack(alignment: .leading, spacing: 0) {
                            if let onCopy, !sensitive {
                                SmartActionsSection(clip: clip, sensitive: sensitive, imageURL: Self.imageURL(of: item), copy: onCopy)
                            }
                            detailsSection(meta)
                        }
                    }
                    .padding(space.three)
                }
                .scrollIndicators(.automatic)
                .onHover { textSelection.pointer(inside: $0) }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > 0.5
                } action: { _, scrolled in
                    scrollState.isScrolled = scrolled
                }
                // Only when there is something to scroll back: a `scrollTo` lays the column out a second time, and
                // on almost every arrow press it is at the top already.
                .onChange(of: clip.id) { _, _ in
                    textSelection.clipChanged()
                    if scrollState.isScrolled { proxy.scrollTo(Self.topAnchorID, anchor: .top) }
                }
            }
            actionBar(sensitive: sensitive, item: item, clip: clip)
                .padding(.horizontal, space.three)
                .padding(.vertical, space.two)
        }
    }

    /// The image file an image preview shows, for QR detection.
    static func imageURL(of item: ClipPreviewItem) -> URL? {
        if case .image(let url, _, _) = item { return url }
        return nil
    }

    /// 32pt kind tile, title (2 lines) and "App \u{00B7} time" subtitle.
    private func header(for clip: Clip, item: ClipPreviewItem, visual: ClipVisualKind?) -> some View {
        let hue: Color = {
            guard let visual else { return tokens.textSecondary }
            if case .colorValue(let swatch) = clip.kind { return swatch }
            return tokens.kind(visual.style)
        }()
        let time = RelativeTime.string(for: clip.createdAt)
        let subtitle = visual == nil ? time : [clip.sourceAppName, time].compactMap { $0 }.joined(separator: " \u{00B7} ")
        return HStack(alignment: .top, spacing: tokens.metrics.space.two) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(visual == nil ? tokens.surfaceInset : hue.opacity(0.18))
                .frame(width: 32, height: 32)
                .overlay {
                    Image(systemName: visual?.symbol ?? "lock.fill")
                        .font(.body.weight(.semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(hue)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(for: clip, item: item, sensitive: visual == nil))
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The user title, else the content's first line; never the content of a sensitive clip.
    static func title(for clip: Clip, item: ClipPreviewItem, sensitive: Bool) -> String {
        if sensitive { return "Sensitive clip" }
        if let title = clip.userTitle, !title.isEmpty { return title }
        switch item {
        case .image(_, let width, let height):
            let size = [width, height].compactMap { $0 }.map(String.init).joined(separator: "\u{00D7}")
            return size.isEmpty ? "Image" : "Image \(size)"
        case .file(_, let name): return name
        default: return clip.previewText.replacingOccurrences(of: "\n", with: " ")
        }
    }

    /// Content in a rounded card on the design-system surface, as tall as the content (60 lines at most).
    private func contentCard(item: ClipPreviewItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return ClipPreviewView(item: item, lineLimit: 60, contentFontSize: 13, isSelectable: textSelection.isEnabled).equatable()
            .padding(tokens.metrics.space.two)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color.primary.opacity(0.05), in: shape)
            .layoutProbe("detail.content")
    }

    private func detailsSection(_ meta: ClipPreviewMetadata) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            InspectorSectionTitle("Details")
            metadataGrid(meta)
        }
    }

    private func metadataGrid(_ meta: ClipPreviewMetadata) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: tokens.metrics.space.two, verticalSpacing: 2) {
            ForEach(Array(meta.rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.label).font(.caption).foregroundStyle(.secondary)
                    Text(row.value).font(.caption).foregroundStyle(.primary)
                        .selectable(textSelection.isEnabled).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// The button bar. The share item changes with every clip, so it goes into the box instead of the bar's inputs.
    private func actionBar(sensitive: Bool, item: ClipPreviewItem, clip: Clip) -> some View {
        let shared = sensitive ? nil : ClipShareItem.make(clip: clip, item: item)
        shareBox.item = shared
        return InspectorActionBar(
            isSensitive: sensitive, isImageLike: clip.isImageLike, canShare: shared != nil, shareBox: shareBox,
            onPaste: onPaste, onQuickLook: onQuickLook
        )
        .equatable()
    }

    private var resizeHandle: some View {
        Color.clear.frame(width: 8)
            .overlay(Color.clear.frame(width: 8).contentShape(Rectangle()).onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }.gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag in
                let base = dragStartWidth ?? width
                dragStartWidth = base
                width = PreviewColumnPreferences.clamp(base - drag.translation.width)
            }.onEnded { _ in
                dragStartWidth = nil
                PreviewColumnPreferences.setWidth(width)
            }))
    }
}
