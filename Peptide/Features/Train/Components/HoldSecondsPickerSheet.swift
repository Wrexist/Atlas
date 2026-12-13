import SwiftUI

/// Opened from a hold's seconds: one wheel in `SetValuePickerSheet`'s
/// style. Each turn writes to the set once the wheel comes to rest, so
/// Done only closes.
struct HoldSecondsPickerSheet: View {
    @Binding var set: SetEntry
    let title: Text

    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title2) private var wheelWidth: CGFloat = 80
    @State private var seconds: Int

    /// The unit after a hold's seconds, on the row and beside the wheel.
    static var secondsSuffix: String {
        String(localized: "hold.secondsSuffix", defaultValue: "s", comment: "Unit after a hold's seconds")
    }

    init(set: Binding<SetEntry>, title: Text) {
        self._set = set
        self.title = title
        _seconds = State(initialValue: set.wrappedValue.heldSeconds)
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: Spacing.xs) {
                NumberWheel(values: Array(SetValueWheelEngine.secondsRange(holding: seconds)), selection: $seconds,
                            accessibilityLabel: Text("Seconds")) { "\($0)" }
                    .frame(width: wheelWidth)
                    .accessibilityIdentifier("set-picker-seconds-wheel")
                Text(Self.secondsSuffix)
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .background { NumberWheelBand() }
            // One wheel's rows fit up to this size, like the set picker's.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.sm)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("set-picker-done")
                        .font(AppFont.subheadline.weight(.semibold))
                        .foregroundStyle(AppColor.accentPrimary)
                }
            }
        }
        .onChange(of: seconds) { _, newSeconds in write(newSeconds) }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func write(_ newSeconds: Int) {
        guard newSeconds != set.heldSeconds else { return }
        var updated = set
        updated.measurement?.seconds = Double(SetEntryLimits.clampHoldSeconds(newSeconds))
        set = updated
    }
}
