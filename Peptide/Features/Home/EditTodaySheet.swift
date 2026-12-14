import SwiftUI

/// Drag-to-reorder + show/hide editor for Today's sections — the
/// `EditBiomarkersSheet` pattern applied to the Today scroll. One list
/// holds every section so a hidden one keeps its place and comes back
/// where it was.
///
/// Writes through the binding the host wires to
/// `dataStore.profile.todayLayout`; the host persists from the sheet's
/// `onDismiss` so a session of edits lands as one save.
struct EditTodaySheet: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var layout: TodayLayout
    /// Why a section shows nothing for this user right now, if it
    /// doesn't — so switching it on isn't a silent no-op.
    var note: (TodaySection) -> String? = { _ in nil }

    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .active
    @AppStorage(TodayDoneEngine.enabledKey) private var shrinksDoneSections = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layout.sections) { section in
                        row(section)
                    }
                    .onMove { source, destination in
                        layout.move(fromOffsets: source, toOffset: destination)
                    }
                } header: {
                    Text("Sections")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(AppColor.textSecondary)
                } footer: {
                    Text("Drag to reorder. Switch a section off to hide it from Today.")
                        .font(AppFont.scaled(11))
                        .foregroundStyle(AppColor.textSecondary)
                }

                Section {
                    Toggle("Shrink finished sections on Today", isOn: $shrinksDoneSections)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                        .tint(AppColor.accentPrimary)
                } footer: {
                    Text("A finished section shows as one line. Tap it to see all of it again.")
                        .font(AppFont.scaled(11))
                        .foregroundStyle(AppColor.textSecondary)
                }

                Section {
                    Button("Reset to default", role: .destructive, action: reset)
                        .disabled(layout == .default)
                }
            }
            .listStyle(.insetGrouped)
            .glassFormStyle()
            .environment(\.editMode, $editMode)
            .navigationTitle("Edit today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func row(_ section: TodaySection) -> some View {
        HStack(spacing: Spacing.md) {
            ZStack {
                Circle()
                    .fill(AppColor.surfaceElevated)
                Image(systemName: section.systemImage)
                    .font(AppFont.scaled(13, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.textSecondary)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(section.displayName)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                if let note = note(section) {
                    Text(note)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)

            Toggle(section.displayName, isOn: visibilityBinding(for: section))
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(AppColor.accentPrimary)
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    private func visibilityBinding(for section: TodaySection) -> Binding<Bool> {
        Binding(
            get: { !layout.isHidden(section) },
            set: { isShown in
                Haptics.selection()
                AppAnimation.with(AppAnimation.springSnappy) {
                    layout.setHidden(section, !isShown)
                }
            }
        )
    }

    private func reset() {
        Haptics.selection()
        AppAnimation.with(AppAnimation.springSnappy) { layout = .default }
    }
}

#Preview {
    struct PreviewHost: View {
        @State var layout = TodayLayout(order: [], hidden: ["weeklyRecap"])
        var body: some View {
            EditTodaySheet(layout: $layout)
        }
    }
    return PreviewHost()
}
