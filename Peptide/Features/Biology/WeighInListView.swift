import SwiftUI

/// Every weigh-in, newest first, so a mistyped one from an earlier day can
/// be removed. Today's sheet only replaces today's entry.
struct WeighInListView: View {
    let unit: MeasurementUnit
    /// Called after a delete, so the chart behind re-reads.
    var onDeleted: (() -> Void)?

    @Environment(DataStore.self) private var dataStore
    @State private var pendingDelete: WeightEntry?

    var body: some View {
        let entries = dataStore.dedupedWeightHistory.reversed()
        List {
            ForEach(entries) { entry in
                row(entry)
                    .editorListRow()
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            pendingDelete = entry
                        }
                    }
            }
        }
        .editorListStyle()
        .overlay {
            if entries.isEmpty {
                EmptyStateView(
                    icon: "scalemass",
                    title: "No weigh-ins yet",
                    message: "Weigh-ins you log show up here.",
                    style: .compact
                )
            }
        }
        .navigationTitle("Weigh-ins")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Delete this weigh-in?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { entry in
            Button("Delete", role: .destructive) { delete(entry) }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { entry in
            Text(deleteMessage(for: entry))
        }
    }

    private func row(_ entry: WeightEntry) -> some View {
        HStack(spacing: Spacing.md) {
            IconTile("scalemass", size: 32)
            Text(entry.date.formatted(.dateTime.weekday(.abbreviated).day().month().year()))
                .font(AppFont.body)
                .foregroundStyle(AppColor.textPrimary)
            Spacer(minLength: Spacing.md)
            Text(unit.weightLabel(entry.kg, fractionDigits: 1))
                .font(AppFont.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.textPrimary)
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    /// With sync on, deleting also removes the sample Atlas wrote to Apple
    /// Health; a weigh-in another app wrote stays there, so the dialog
    /// only promises Atlas's own copy.
    private func deleteMessage(for entry: WeightEntry) -> String {
        let weight = unit.weightLabel(entry.kg, fractionDigits: 1)
        let day = entry.date.formatted(.dateTime.weekday(.wide).day().month())
        return HealthSyncSettings.isEnabled
            ? String(localized: "\(weight) on \(day) is removed. If Atlas saved it to Apple Health, it goes there too.")
            : String(localized: "\(weight) on \(day) is removed.")
    }

    private func delete(_ entry: WeightEntry) {
        dataStore.deleteWeighIns(onDayOf: entry.date)
        pendingDelete = nil
        Haptics.success()
        onDeleted?()
    }
}
