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
                    .editorListRow()
                } header: {
                    EditorSectionHeader(title: Text("Sections"))
                        .textCase(nil)
                } footer: {
                    EditorFootnote(text: Text("Drag to reorder. Switch a section off to hide it from Today."))
                }

                Section {
                    Toggle(isOn: $shrinksDoneSections) {
                        Text("Shrink finished sections on Today")
                            .font(AppFont.body)
                            .foregroundStyle(AppColor.textPrimary)
                    }
                    .editorListRow()
                } footer: {
                    EditorFootnote(text: Text("A finished section shows as one line. Tap it to see all of it again."))
                }

                Section {
                    Button(role: .destructive, action: reset) {
                        Text("Reset to default")
                            .font(AppFont.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(layout == .default)
                    .editorListRow()
                }
            }
            .editorListStyle()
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
            IconTile(section.systemImage, size: 32)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(section.displayName)
                    .font(AppFont.body)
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
