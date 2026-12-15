import SwiftUI

/// Diet, pregnancy and interacting medicines: the facts that turn the
/// catalog's general cautions into personal ones and steer the advice.
/// Every answer is optional and saved as it changes.
struct HealthFactsSheet: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @State private var facts: HealthFacts
    @State private var isShowingLabs = false

    init(facts: HealthFacts?) {
        _facts = State(initialValue: facts ?? HealthFacts(updatedAt: Date()))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    Text("Winday uses this to flag supplements that don't suit you and to suggest ones that do. Skip anything you'd rather not say.")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    section("Diet") {
                        GlassSegmentedControl(
                            options: HealthFacts.Diet.allCases,
                            selected: Binding(
                                get: { facts.diet ?? .omnivore },
                                set: { choice in change { $0.diet = choice } }
                            ),
                            label: { LocalizedStringKey($0.title) }
                        )
                        .accessibilityIdentifier("healthFactsDiet")
                    }

                    section("Pregnant or breastfeeding") {
                        VStack(spacing: 0) {
                            ForEach(HealthFacts.Pregnancy.allCases) { choice in
                                pregnancyRow(choice)
                                if choice != HealthFacts.Pregnancy.allCases.last {
                                    Divider().overlay(AppColor.glassBorder)
                                }
                            }
                        }
                        .padding(.horizontal, Spacing.lg)
                        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
                    }

                    section("Medicines and conditions") {
                        VStack(spacing: 0) {
                            ForEach(HealthFacts.Flag.choices) { flag in
                                flagRow(flag)
                                if flag != HealthFacts.Flag.choices.last {
                                    Divider().overlay(AppColor.glassBorder)
                                }
                            }
                        }
                        .padding(.horizontal, Spacing.lg)
                        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
                    }

                    section("Blood tests") {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            labRow(.vitaminD)
                            Divider().overlay(AppColor.glassBorder)
                            labRow(.ferritin)
                            Text("Results from the last year steer the vitamin D and iron advice.")
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                            GlassButton(title: "Add a result", icon: "plus", style: .secondary, isFullWidth: true) {
                                isShowingLabs = true
                            }
                            .accessibilityIdentifier("healthFactsAddLab")
                        }
                        .padding(Spacing.lg)
                        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
                    }

                    Label("Stays on your devices and in your iCloud. It is never sent to Winday's AI.", systemImage: "lock.fill")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.xxxl)
                .readableContentWidth()
            }
            .background(AppColor.background.ignoresSafeArea())
            .sheet(isPresented: $isShowingLabs) {
                LabsView(presentedModally: true)
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .navigationTitle("About you")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("healthFactsDone")
                }
            }
        }
    }

    /// One answer per row: "Trying to conceive" and "Breastfeeding" don't
    /// fit a four-way segmented control without shrinking.
    private func pregnancyRow(_ choice: HealthFacts.Pregnancy) -> some View {
        let isSelected = (facts.pregnancy ?? .no) == choice
        return Button {
            change { $0.pregnancy = choice }
        } label: {
            HStack {
                Text(choice.title)
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                Spacer(minLength: Spacing.sm)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(AppColor.accentPrimary)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: Spacing.minimumHitTarget)
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("healthFactsPregnancy-\(choice.rawValue)")
    }

    private func labRow(_ panel: LabPanel) -> some View {
        let reading = SupplementAdviceEngine.latest(
            panel, in: dataStore.profile.labHistory, now: Date(), calendar: .current
        )
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Text(panel.displayName)
                .font(AppFont.body)
                .foregroundStyle(AppColor.textPrimary)
            Spacer(minLength: Spacing.sm)
            if let reading {
                VStack(alignment: .trailing, spacing: Spacing.xxs) {
                    Text(verbatim: "\(reading.value.formatted(.number.precision(.fractionLength(0...1)))) \(panel.canonicalUnit)")
                        .font(AppFont.headline)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textPrimary)
                    Text(reading.date.formatted(.dateTime.day().month(.abbreviated).year()))
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }
            } else {
                Text("Not added")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func flagRow(_ flag: HealthFacts.Flag) -> some View {
        Toggle(isOn: Binding(
            get: { facts.flags.contains(flag) },
            set: { isOn in
                change { if isOn { $0.flags.insert(flag) } else { $0.flags.remove(flag) } }
            }
        )) {
            Text(flag.toggleTitle)
                .font(AppFont.body)
                .foregroundStyle(AppColor.textPrimary)
        }
        .tint(AppColor.accentPrimary)
        .frame(minHeight: Spacing.minimumHitTarget)
        .padding(.vertical, Spacing.xs)
        .accessibilityIdentifier("healthFactsFlag-\(flag.rawValue)")
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title)
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textSecondary)
            content()
        }
    }

    /// Applies the edit, stamps it and saves it straight away.
    private func change(_ edit: (inout HealthFacts) -> Void) {
        Haptics.selection()
        edit(&facts)
        facts.updatedAt = Date()
        dataStore.saveHealthFacts(facts)
    }
}
