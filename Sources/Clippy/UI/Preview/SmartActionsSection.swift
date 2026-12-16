import SwiftUI

/// "Actions" in the preview inspector: what the clip's content offers (open its link, call its number,
/// add its date to Calendar, read its QR code). Detection runs off the main thread after the cursor settles,
/// so arrowing through the list never waits on it; results are cached per clip.
struct SmartActionsSection: View {
    @Environment(\.clippyTokens) private var tokens
    let clip: Clip
    let sensitive: Bool
    /// The image file for image clips (QR codes); nil otherwise.
    let imageURL: URL?
    /// Writes text to the clipboard as the panel's own write.
    let copy: (String) -> Void

    @State private var actions: [SmartAction] = []
    /// The action that just ran, for its row's "Copied" or "Opened" feedback.
    @State private var feedback: (id: String, text: String)?

    /// Wait before detecting a clip that is not cached yet; a cursor that keeps moving cancels it.
    static let settleDelay: Duration = .milliseconds(120)

    var body: some View {
        let key = SmartActionCache.Key(clip: clip)
        // The task sits on the conditional as a whole, so it keeps running when the rows appear.
        content
            .task(id: TaskKey(key: key, sensitive: sensitive)) { await load(key: key) }
    }

    /// Most clips have no actions, and arrowing through them should cost next to nothing: with none, the section
    /// is a zero-height placeholder that only carries the detection task (not a Group: a modifier on a Group
    /// applies to its children, so with no rows there was no view to run the task on and detection never started).
    @ViewBuilder private var content: some View {
        if actions.isEmpty {
            Color.clear.frame(height: 0).accessibilityHidden(true)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                InspectorSectionTitle("Actions")
                ForEach(actions) { action in row(action) }
            }
            .padding(.bottom, tokens.metrics.space.three)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Actions")
        }
    }

    private struct TaskKey: Equatable {
        let key: SmartActionCache.Key
        let sensitive: Bool
    }

    private func load(key: SmartActionCache.Key) async {
        if feedback != nil { feedback = nil }
        if let cached = SmartActionCache.shared.actions(for: key) {
            if cached != actions { actions = cached }
            return
        }
        if !actions.isEmpty { actions = [] }
        try? await Task.sleep(for: Self.settleDelay)
        guard !Task.isCancelled else { return }
        let clip = self.clip, imageURL = self.imageURL, sensitive = self.sensitive
        let found = await Task.detached(priority: .userInitiated) {
            SmartActionCache.detect(clip: clip, imageURL: imageURL, sensitive: sensitive)
        }.value
        SmartActionCache.shared.store(found, for: key)
        guard !Task.isCancelled else { return }
        if found != actions { actions = found }
    }

    private func row(_ action: SmartAction) -> some View {
        let done = feedback?.id == action.id ? feedback?.text : nil
        return Button {
            run(action)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: tokens.metrics.space.two) {
                Image(systemName: done == nil ? action.symbol : "checkmark")
                    .font(.callout)
                    .foregroundStyle(done == nil ? tokens.accentText : tokens.success)
                    .frame(width: 18, alignment: .center)
                VStack(alignment: .leading, spacing: 1) {
                    Text(done ?? action.title)
                        .font(.callout)
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if done == nil, let detail = action.detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(InspectorRowButtonStyle())
        .help(action.detail.map { "\(action.title)\n\($0)" } ?? action.title)
        .accessibilityLabel(action.title)
    }

    private func run(_ action: SmartAction) {
        switch SmartActionPerformer.perform(action, copy: copy) {
        case .copied: show("Copied", for: action)
        case .opened: show("Opened", for: action)
        case .failed(let message): show(message, for: action)
        }
    }

    private func show(_ text: String, for action: SmartAction) {
        feedback = (action.id, text)
        let shown = action.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if feedback?.id == shown { feedback = nil }
        }
    }
}

/// A small section title in the inspector ("Details", "Actions"), as in Finder's Get Info.
struct InspectorSectionTitle: View {
    @Environment(\.clippyTokens) private var tokens
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tokens.textSecondary)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Full-width inspector row: plain at rest, an inset fill on hover and press.
struct InspectorRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        InspectorRow(configuration: configuration)
    }

    private struct InspectorRow: View {
        @Environment(\.clippyTokens) private var tokens
        @State private var hovered = false
        let configuration: ButtonStyleConfiguration

        var body: some View {
            configuration.label
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    (configuration.isPressed || hovered) ? tokens.surfaceInset : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onHover { hovered = $0 }
        }
    }
}
