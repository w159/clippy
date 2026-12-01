import SwiftUI

/// The total-clips limit and current usage rows, placed inside the History "Limits" section.
struct DataStorageSection: View {
    @Environment(\.clippyTokens) private var tokens
    @State private var ceiling = StorageCeiling.current
    @State private var usage: StorageUsage?

    /// Creates the section.
    init() {}

    var body: some View {
        Group {
            LabeledContent("Total clips, including categories") {
                Stepper(value: $ceiling, in: StorageCeiling.minimum...1_000_000, step: 500) {
                    Text("\(ceiling.formatted()) clips").monospacedDigit().frame(minWidth: 110, alignment: .trailing)
                }
                .onChange(of: ceiling) { _, value in StorageCeiling.current = value; reloadUsage() }
            }
            LabeledContent("In use") {
                HStack(spacing: 6) {
                    if usage?.isNearCeiling == true {
                        Label("Near limit", systemImage: "exclamationmark.triangle.fill").foregroundStyle(tokens.warning)
                    }
                    Text(usageDetail).monospacedDigit()
                }
            }
        }
        .onAppear(perform: reloadUsage)
    }

    private var usageDetail: String {
        guard let usage else { return "Counting\u{2026}" }
        return "\(usage.count.formatted()) of \(usage.ceiling.formatted())"
    }

    private func reloadUsage() { usage = try? ClipDatabase.shared.storageUsage() }
}
