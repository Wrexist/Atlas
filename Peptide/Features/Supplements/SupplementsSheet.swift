import SwiftUI

/// The user's daily supplements: each with its last seven days and its
/// run of days in a row, plus one-tap presets to add more. Setting one up
/// is a single tap on a preset; time of day and a reminder are a tap on
/// the card away, never required.
struct SupplementsSheet: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var editing: EditTarget?
    @State private var isScanning = false
    @State private var isEditingFacts = false
    @State private var signals: SupplementAdviceEngine.Signals?
    @State private var dismissed = SupplementAdviceCollector.dismissed()
    @State private var times = SupplementPlanEngine.Times(settings: .defaults(training: nil))
    @State private var foodIntake: [String: Double] = [:]
    @State private var keptTimes = SupplementAdviceCollector.keptTimes()

    private struct EditTarget: Identifiable {
        let supplement: Supplement
        let isNew: Bool
        var id: UUID { supplement.id }
    }

    private var supplements: [Supplement] {
        SupplementEngine.ordered(dataStore.profile.supplements)
    }

    private var currentAdvice: [SupplementAdviceEngine.Advice] {
        guard let signals else { return [] }
        return SupplementAdviceEngine.advice(
            signals, facts: dataStore.profile.healthFacts, supplements: supplements,
            dismissed: dismissed, now: Date(), calendar: .current
        )
    }

    /// The popular catalog entries not already on the list, matched by
    /// catalog id or name so a renamed one frees its chip again.
    private var availablePopular: [SupplementCatalogEntry] {
        let onList = Set(supplements.compactMap { SupplementCatalog.entry(for: $0)?.id })
        return SupplementCatalog.popular.filter { !onList.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    Text("One check a day, on Today or in Meals. Open one to see when and with what it works best.")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)

                    let advice = currentAdvice
                    let slipping = SupplementAdviceEngine.slipping(
                        supplements, now: Date(), calendar: .current,
                        pausedDayKeys: dataStore.profile.routinePause?.dayKeys ?? []
                    )
                    if !advice.isEmpty || !slipping.isEmpty {
                        SupplementAdviceCard(
                            advice: advice,
                            slipping: slipping,
                            facts: dataStore.profile.healthFacts,
                            onAdd: add,
                            onDismiss: { id in
                                SupplementAdviceCollector.dismiss(id)
                                AppAnimation.with(AppAnimation.springSnappy) {
                                    dismissed = SupplementAdviceCollector.dismissed()
                                }
                            }
                        )
                    }

                    let rhythm = SupplementRhythmEngine.suggestions(
                        supplements, times: times, kept: keptTimes, now: Date(), calendar: .current
                    )
                    if !rhythm.isEmpty {
                        SupplementRhythmCard(
                            suggestions: rhythm,
                            onMove: { suggestion in
                                AppAnimation.with(AppAnimation.springSnappy) {
                                    dataStore.saveSupplement(SupplementRhythmEngine.applying(suggestion, times: times))
                                }
                            },
                            onKeep: { suggestion in
                                SupplementAdviceCollector.keepTime(suggestion.supplement.id)
                                AppAnimation.with(AppAnimation.springSnappy) {
                                    keptTimes = SupplementAdviceCollector.keptTimes()
                                }
                            }
                        )
                    }

                    if !supplements.isEmpty {
                        SupplementDayPlanCard(supplements: supplements, times: times, foodIntake: foodIntake) { planned in
                            AppAnimation.with(AppAnimation.springSnappy) { dataStore.saveSupplements(planned) }
                        }
                        VStack(spacing: Spacing.md) {
                            ForEach(supplements) { supplement in
                                card(supplement)
                                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            }
                        }
                    }

                    addSection
                    healthFactsRow
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.xxxl)
                .readableContentWidth()
                .appAnimation(AppAnimation.springSnappy, value: supplements)
            }
            .background(AppColor.background.ignoresSafeArea())
            .task {
                signals = await SupplementAdviceCollector.signals(dataStore: dataStore)
            }
            .task {
                times = SupplementPlanEngine.Times(
                    settings: .load(training: dataStore.profile.trainingPreferences),
                    bedtime: SupplementPlanEngine.bedtime(
                        work: dataStore.profile.workSchedule, tonight: Date(), calendar: .current,
                        closed: EveningClose.closed(on: Date())
                    )
                )
                foodIntake = SupplementLabelEngine.foodIntake(lastWeekOfMeals())
            }
            .navigationTitle("Supplements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $isEditingFacts) {
                HealthFactsSheet(facts: dataStore.profile.healthFacts)
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $isScanning) {
                SupplementScanSheet()
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .sheet(item: $editing) { target in
                SupplementEditSheet(
                    supplement: target.supplement,
                    isNew: target.isNew,
                    times: times,
                    onSave: { dataStore.saveSupplement($0) },
                    onDelete: { id in
                        AppAnimation.with(AppAnimation.springSnappy) { dataStore.deleteSupplement(id: id) }
                    }
                )
                .environment(dataStore)
            }
        }
    }

    // MARK: - Cards

    private func card(_ supplement: Supplement) -> some View {
        let now = Date()
        let streak = SupplementEngine.streak(
            supplement, now: now, frozenDayKeys: dataStore.profile.streakFreezeDays,
            pausedDayKeys: dataStore.pausedDayKeys, calendar: .current
        )
        let week = SupplementEngine.week(supplement, now: now, calendar: .current)
        let takenThisWeek = week.filter(\.isTaken).count
        return Button {
            Haptics.impact(.light)
            editing = EditTarget(supplement: supplement, isNew: false)
        } label: {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                HStack(spacing: Spacing.md) {
                    Image(systemName: supplement.symbol)
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(width: Spacing.minimumHitTarget, height: Spacing.minimumHitTarget)
                        .background(Circle().fill(AppColor.surfaceSecondary))

                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(supplement.name)
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        if !supplement.detailText.isEmpty {
                            Text(supplement.detailText)
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textTertiary)
                        }
                        if let entry = SupplementCatalog.entry(for: supplement) {
                            Label(entry.timing.title, systemImage: entry.timing.symbol)
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textSecondary)
                            if let warning = SupplementSafetyEngine.warnings(
                                for: entry, facts: dataStore.profile.healthFacts
                            ).first {
                                Label(warning.text, systemImage: "exclamationmark.triangle.fill")
                                    .font(AppFont.caption2)
                                    .foregroundStyle(AppColor.warning)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    Spacer(minLength: Spacing.sm)

                    if streak > 0 {
                        Label(String(streak), systemImage: "flame.fill")
                            .font(AppFont.chipText)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(AppColor.accentLight)
                    }
                    if supplement.reminderEnabled, supplement.minuteOfDay != nil {
                        Image(systemName: "bell.fill")
                            .font(AppFont.scaled(11, weight: .semibold))
                            .foregroundStyle(AppColor.textTertiary)
                    }
                    Image(systemName: "chevron.right")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.textTertiary)
                }

                weekDots(week)
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.controlCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(supplement.name))
        .accessibilityValue(
            Text("Days in a row: \(streak). Taken \(takenThisWeek) of the last 7 days.")
                + Text(verbatim: warningText(for: supplement))
        )
        .accessibilityHint(Text("Opens the supplement's settings"))
    }

    private func warningText(for supplement: Supplement) -> String {
        guard let entry = SupplementCatalog.entry(for: supplement) else { return "" }
        return SupplementSafetyEngine.warnings(for: entry, facts: dataStore.profile.healthFacts).first.map { " " + $0.text } ?? ""
    }

    /// The last seven completed days of meals; today is still filling up.
    private func lastWeekOfMeals() -> [[MealEntry]] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (1...7).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map { dataStore.mealEntries(for: $0) }
        }
    }

    // MARK: - About you

    private var healthFactsSummary: String {
        guard let facts = dataStore.profile.healthFacts, !facts.isEmpty else {
            return String(localized: "Diet, pregnancy and medicines, for advice that fits you")
        }
        var parts: [String] = []
        if let diet = facts.diet, diet != .omnivore { parts.append(diet.title) }
        if let pregnancy = facts.pregnancy, pregnancy != .no { parts.append(pregnancy.title) }
        if !facts.flags.isEmpty { parts.append(String(localized: "\(facts.flags.count) medicines or conditions")) }
        return parts.isEmpty ? String(localized: "Nothing that changes the advice") : parts.formatted(.list(type: .and))
    }

    private var healthFactsRow: some View {
        Button {
            Haptics.impact(.light)
            isEditingFacts = true
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: "person.text.rectangle")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.accentLight)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("About you")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(healthFactsSummary)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                }
                Spacer(minLength: Spacing.sm)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.controlCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("supplementHealthFacts")
    }

    /// Seven quiet dots, oldest first, with today ringed.
    private func weekDots(_ week: [SupplementEngine.DayDot]) -> some View {
        HStack(spacing: 0) {
            ForEach(week) { dot in
                VStack(spacing: Spacing.xs) {
                    Circle()
                        .fill(dot.isTaken ? AppColor.accentPrimary : AppColor.surfaceSecondary)
                        .overlay {
                            if dot.isToday {
                                Circle().strokeBorder(AppColor.accentLight, lineWidth: 1.5)
                            }
                        }
                        .frame(width: Spacing.md, height: Spacing.md)
                    Text(dot.day.formatted(.dateTime.weekday(.narrow)))
                        .font(AppFont.badgeSmall)
                        .foregroundStyle(dot.isToday ? AppColor.textPrimary : AppColor.textTertiary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Add

    private var addSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Add")
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textSecondary)

            FlowLayout(spacing: Spacing.sm) {
                ForEach(availablePopular) { entry in
                    chip(entry.name.text(locale), symbol: entry.symbol) { add(entry) }
                        .accessibilityHint(Text("Adds \(entry.name.text(locale)) with \(entry.amount.text(locale))"))
                }
                chip(String(localized: "Scan"), symbol: "barcode.viewfinder") {
                    isScanning = true
                }
                .accessibilityHint(Text("Scan the barcode or photograph the label"))
                .accessibilityIdentifier("supplementScan")
                chip(String(localized: "Custom"), symbol: "plus") {
                    editing = EditTarget(supplement: Supplement(name: ""), isNew: true)
                }
                .accessibilityHint(Text("Name your own supplement"))
            }

            NavigationLink {
                SupplementCatalogView(onAdd: add)
            } label: {
                HStack(spacing: Spacing.md) {
                    Image(systemName: "books.vertical")
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(AppColor.accentLight)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Browse all \(SupplementCatalog.all.count) supplements")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        Text("Evidence, dose, timing and what to combine")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer(minLength: Spacing.sm)
                    Image(systemName: "chevron.right")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.textTertiary)
                        .accessibilityHidden(true)
                }
                .padding(Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassSurface(cornerRadius: Spacing.controlCornerRadius)
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("supplementCatalogLink")
            .padding(.top, Spacing.sm)
        }
    }

    private func chip(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(AppFont.chipText)
                .foregroundStyle(AppColor.textPrimary)
                .padding(.horizontal, Spacing.md)
                .frame(minHeight: Spacing.minimumHitTarget)
                .glassControl(.capsule, interactive: false)
        }
        .buttonStyle(ScalePressStyle())
    }

    /// A catalog entry goes straight onto the list with its usual amount.
    private func add(_ entry: SupplementCatalogEntry) {
        Haptics.success()
        AppAnimation.with(AppAnimation.springSnappy) {
            dataStore.saveSupplement(entry.makeSupplement(locale: locale))
        }
    }
}
