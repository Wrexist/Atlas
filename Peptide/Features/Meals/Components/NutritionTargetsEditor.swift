import SwiftUI

/// Standalone NavigationStack-wrapped editor for the user's daily
/// calorie + macro targets. Mounted from the Meals tab's
/// `HomeMealsSection` and the Today tab's "see calorie target" tap.
///
/// The editor folds in everything the profile knows — body metrics +
/// the user's stated goal — to surface a one-tap "Recommended for you"
/// target via `NutritionMath.recommendedTargets`, plus three goal presets
/// (Lose fat / Maintain / Build muscle) for users who'd rather just pick a
/// goal than reason about numbers. The recommendation always renders — when
/// body stats are missing it falls back to the matching preset's sensible
/// default, so the screen is never a wall of zeros and never hides the help.
/// On first open with no saved targets the recommendation auto-fills. The
/// whole surface uses the app's Liquid Glass language: a live calorie hero,
/// a proportional macro bar, and glass input cards.
///
/// Two preset extensions on `NutritionTargets` live alongside this view
/// because they're its closest collaborators — `.placeholder` for "user
/// hasn't computed targets yet, render with sensible bounds", and
/// `.zero` as the initial seed when the editor opens without values.
struct NutritionTargetsEditor: View {
    // Number fields and unit labels hold scaling text, so their widths
    // scale with Dynamic Type instead of clipping "kcal" or "2500".
    @ScaledMetric(relativeTo: .body) private var fieldWidth: CGFloat = 90
    @ScaledMetric(relativeTo: .caption2) private var unitWidth: CGFloat = 28
    /// The input rows' icon tile grows with its caption-scaled glyph.
    @ScaledMetric(relativeTo: .caption2) private var iconTileSide: CGFloat = 30
    let initial: NutritionTargets
    /// Body metrics + goal used to compute the recommendation. Passed in
    /// from the call site's `dataStore.profile` so the editor stays free
    /// of a DataStore dependency.
    var bodyMetrics: BodyMetrics = .unspecified
    var goalRaw: String? = nil
    /// The saved diet phase. Nil keeps the goal's fixed percentage until
    /// the user picks a pace.
    var savedPhase: DietPhase? = nil
    /// Expenditure estimate from `DataStore.expenditureEstimate()` —
    /// adaptive when enough intake + weigh-ins are logged, else formula.
    var expenditure: AdaptiveTDEEEngine.Estimate? = nil
    /// The saved adaptive switch and the targets it follows, from
    /// `DataStore.adaptiveTargetsSetting`.
    var adaptive = AdaptiveTargetsSetting(isEnabled: true, followedTargets: nil)
    /// Today's checklist water goal and counted meals, edited here beside
    /// the calories they sit next to on Today.
    var checklistGoals: DailyChecklistGoals = .default
    /// The targets, the adaptive switch with what it may follow, the
    /// checklist goals, and the diet phase when the user picked or changed
    /// it (nil leaves the saved one alone).
    let onSave: (NutritionTargets, AdaptiveTargetsSetting, DailyChecklistGoals, DietPhase?) -> Void
    let onCancel: () -> Void

    @State private var calories: String = ""
    @State private var protein: String = ""
    @State private var carbs: String = ""
    @State private var fat: String = ""
    @State private var fiber: String = ""
    /// The fields as the editor opened, so only real edits ask before
    /// being discarded.
    @State private var openedFields: [String] = []
    @FocusState private var focusedField: Field?
    /// The adaptive switch as drafted in this sheet; handed to `onSave`
    /// only on Save so Cancel really discards it. Seeded from
    /// `adaptive` on appear.
    @State private var useAdaptiveDraft = true
    /// Device-local, so it saves at once rather than with the draft.
    @AppStorage(UncountedDaysEngine.asksKey) private var asksAboutIncomplete = true
    /// Device-local too, so it saves at once.
    @AppStorage(WeeklyPrepEngine.leftoverOfferKey) private var offersLeftovers = true
    @State private var goalsDraft: DailyChecklistGoals = .default
    /// Seeded from `savedPhase` on appear; the recommendation plans
    /// calories for it. Nil until a pace is picked.
    @State private var phaseDraft: DietPhase?

    private enum Field: Hashable { case calories, protein, carbs, fat, fiber }

    /// Calories per gram, for the live macro→calorie readout.
    private static let kcalProtein = 4, kcalCarbs = 4, kcalFat = 9

    /// Personalised recommendation for the user's stated goal. Falls back to
    /// the matching preset's fixed default when body metrics are incomplete,
    /// so the editor always leads with a usable target instead of zeros.
    private var recommended: NutritionTargets {
        personalRecommendation ?? NutritionMath.Preset.matching(intent).fallback
    }

    /// Nil when body metrics can't give a maintenance estimate, so no
    /// weekly rate can move the calories.
    private var personalRecommendation: NutritionTargets? {
        NutritionMath.recommendedTargets(
            for: bodyMetrics,
            goalRaw: goalRaw,
            maintenanceKcal: adaptiveMaintenance,
            phase: phaseDraft
        )
    }

    private var intent: NutritionMath.GoalIntent {
        phaseDraft?.direction.intent ?? NutritionMath.GoalIntent(goalRaw: goalRaw)
    }

    /// The drafted phase when it differs from the saved one; only then is
    /// a phase handed to `onSave`.
    private var changedPhase: DietPhase? {
        guard let phaseDraft, !(savedPhase?.isSame(as: phaseDraft) ?? false) else { return nil }
        return phaseDraft
    }

    /// Measured maintenance calories when adaptive targets are on and the
    /// estimate rests on logged data; nil means "use the formula".
    private var adaptiveMaintenance: Double? {
        guard useAdaptiveDraft, let expenditure, expenditure.source == .adaptive else { return nil }
        return Double(expenditure.kcal)
    }

    /// True once full body stats exist — decides whether the recommendation
    /// is personalised or a generic starting point.
    private var hasPersonalStats: Bool { bodyMetrics.isComplete }

    private var goalLabel: String {
        intent.shortLabel
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: Spacing.lg) {
                        summaryCard
                        if let expenditure {
                            expenditureCard(expenditure)
                        }
                        paceCard
                        recommendedCard(recommended)
                        presetsCard
                        caloriesCard
                        macrosCard
                        checklistGoalsCard
                    }
                    .padding(.horizontal, Spacing.screenPadding)
                    .padding(.top, Spacing.md)
                    .padding(.bottom, Spacing.xxxxl)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Daily targets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges, onCancel: onCancel)
                        .foregroundStyle(AppColor.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .fontWeight(.semibold)
                        .disabled(!isValid)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                        .fontWeight(.semibold)
                }
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .onAppear {
            useAdaptiveDraft = adaptive.isEnabled
            goalsDraft = checklistGoals
            phaseDraft = savedPhase
            hydrate()
            openedFields = fields
        }
    }

    // MARK: - Live summary

    /// Hero card: the entered calories big, with a proportional macro
    /// bar underneath that animates as the user edits. Reads live from
    /// the parsed fields so the screen always reflects the current draft.
    private var summaryCard: some View {
        GlassCard(tinted: true) {
            VStack(spacing: Spacing.md) {
                VStack(spacing: 2) {
                    Text("\(intValue(calories))")
                        .font(AppFont.scaled(48, weight: .light, relativeTo: .largeTitle))
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textPrimary)
                        .contentTransition(.numericText())
                    Text("kcal per day")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                }

                macroBar
                macroSumCheck

                HStack(spacing: Spacing.lg) {
                    macroLegend(.protein, "Protein", grams: intValue(protein), tint: AppColor.macroProtein)
                    macroLegend(.carbs, "Carbs", grams: intValue(carbs), tint: AppColor.macroCarbs)
                    macroLegend(.fat, "Fat", grams: intValue(fat), tint: AppColor.macroFat)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var macroBar: some View {
        let p = Double(intValue(protein) * Self.kcalProtein)
        let c = Double(intValue(carbs) * Self.kcalCarbs)
        let f = Double(intValue(fat) * Self.kcalFat)
        let total = max(p + c + f, 1)
        return GeometryReader { geo in
            HStack(spacing: 2) {
                segment(width: geo.size.width * p / total, tint: AppColor.macroProtein)
                segment(width: geo.size.width * c / total, tint: AppColor.macroCarbs)
                segment(width: geo.size.width * f / total, tint: AppColor.macroFat)
            }
            .appAnimation(AppAnimation.springSmooth, value: total)
        }
        .frame(height: 10)
        .background(Capsule().fill(AppColor.surfaceSecondary.opacity(0.6)))
        .clipShape(Capsule())
    }

    private var macroCalories: Int {
        intValue(protein) * Self.kcalProtein + intValue(carbs) * Self.kcalCarbs + intValue(fat) * Self.kcalFat
    }

    /// Macros rarely land exactly on the calorie target, so this only
    /// turns to warning when they're more than 10% apart.
    private var macroSumCheck: some View {
        let target = intValue(calories)
        let isOff = target > 0 && Double(abs(macroCalories - target)) > Double(target) * 0.10
        return Text("Macros = \(macroCalories) kcal")
            .font(AppFont.caption2)
            .monospacedDigit()
            .foregroundStyle(isOff ? AppColor.warning : AppColor.textSecondary)
            .contentTransition(.numericText())
    }

    private func segment(width: CGFloat, tint: Color) -> some View {
        Capsule().fill(tint.opacity(0.9)).frame(width: max(0, width))
    }

    private func macroLegend(_ kind: MacroKind, _ label: LocalizedStringKey, grams: Int, tint: Color) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                MacroIcon(kind, size: 12)
                    .foregroundStyle(tint)
                Text(label)
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
            }
            Text("\(grams) g")
                .font(AppFont.scaled(16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.textPrimary)
        }
        // "Kolhydrater" in a third of the card broke mid-word at larger
        // text sizes; shrink a little rather than wrap.
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Pace

    /// Lose, maintain or gain, and the weekly rate the recommendation
    /// plans calories for.
    private var paceCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Pace")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)

                HStack(spacing: Spacing.sm) {
                    ForEach(DietPhase.Direction.allCases) { direction in
                        directionChip(direction)
                    }
                }

                if let phaseDraft, phaseDraft.direction != .maintain {
                    rowDivider
                    if personalRecommendation != nil {
                        rateStepper(phaseDraft)
                    } else {
                        // The preset fallback ignores the rate, so a stepper
                        // here would change no numbers.
                        Text("Add your height and age in Profile to plan calories from a weekly rate")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if phaseDraft == nil {
                    Text("Pick a pace to plan calories from a weekly rate")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func directionChip(_ direction: DietPhase.Direction) -> some View {
        let isOn = phaseDraft?.direction == direction
        return Button {
            guard !isOn else { return }
            Haptics.selection()
            updatePhase(DietPhase(direction: direction, updatedAt: Date()))
        } label: {
            Text(direction.title)
                .font(AppFont.chipText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isOn ? AppColor.onAccent : AppColor.textPrimary)
                .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                .background { chipBackground(isOn: isOn) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func rateStepper(_ phase: DietPhase) -> some View {
        let title = rateTitle(phase)
        let detail = rateDetail(phase)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Stepper(
                value: rateBinding(phase),
                in: phase.direction.allowedBasisPoints,
                step: DietPhase.stepBasisPoints
            ) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: title)
                        .font(AppFont.scaled(16, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textPrimary)
                        .contentTransition(.numericText())
                    if let detail {
                        Text(verbatim: detail)
                            .font(AppFont.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
            }
            .accessibilityValue(Text(verbatim: [title, detail].compactMap { $0 }.joined(separator: ", ")))
            if !phase.isRecommendedRate {
                Text("Outside the recommended \(recommendedRangeText(phase.direction)) a week")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            } else if phase.slowsMuscleGain(atKg: bodyMetrics.weightKg, goalRaw: goalRaw) {
                Text("A gentler pace protects muscle growth")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func ratePercentText(_ phase: DietPhase) -> String {
        String(localized: "\(Self.percent(phase.weeklyBasisPoints, fractionDigits: 2...2)) of body weight")
    }

    /// "0.40 kg per week" from the current weight, or the share of body
    /// weight when no weight is known.
    private func rateTitle(_ phase: DietPhase) -> String {
        guard let kg = bodyMetrics.weightKg, kg > 0 else { return ratePercentText(phase) }
        let unit = bodyMetrics.unit
        let weekly = unit.weightValue(abs(phase.weeklyChangeKg(atKg: kg)), fractionDigits: 2...2)
        return String(localized: "\(weekly) \(unit.weightSuffix) per week")
    }

    private func rateDetail(_ phase: DietPhase) -> String? {
        guard let kg = bodyMetrics.weightKg, kg > 0 else { return nil }
        return ratePercentText(phase)
    }

    private func recommendedRangeText(_ direction: DietPhase.Direction) -> String {
        let range = direction.recommendedBasisPoints
        return "\(Self.percent(range.lowerBound, fractionDigits: 0...2))–\(Self.percent(range.upperBound, fractionDigits: 0...2))"
    }

    private static func percent(_ basisPoints: Int, fractionDigits: ClosedRange<Int>) -> String {
        (Double(basisPoints) / 10_000).formatted(.percent.precision(.fractionLength(fractionDigits)))
    }

    private func rateBinding(_ phase: DietPhase) -> Binding<Int> {
        Binding(
            get: { phaseDraft?.weeklyBasisPoints ?? phase.weeklyBasisPoints },
            set: { points in
                var next = phaseDraft ?? phase
                next.weeklyBasisPoints = points
                next.updatedAt = Date()
                updatePhase(next)
            }
        )
    }

    /// Moves the draft to `next`, carrying the numbers along while they
    /// are the recommendation, so the calories follow the pace.
    private func updatePhase(_ next: DietPhase) {
        let followsRecommendation = matchesDraft(recommended)
        phaseDraft = next
        if followsRecommendation { apply(recommended) }
    }

    // MARK: - Recommended

    private func recommendedCard(_ rec: NutritionTargets) -> some View {
        let isApplied = matchesDraft(rec)
        return GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "wand.and.stars")
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(AppColor.accentLight)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Recommended for you")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        recommendationSubtitle
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: Spacing.sm) {
                    recChip("\(rec.calories)", spoken: Text("\(rec.calories) kilocalories"), tint: AppColor.accentLight) {
                        Text("kcal")
                            .font(AppFont.scaled(11, weight: .semibold))
                    }
                    recChip("\(rec.proteinG)", spoken: Text("\(rec.proteinG) grams protein"), tint: AppColor.macroProtein) {
                        recLabel(.protein, "Protein")
                    }
                    recChip("\(rec.carbsG)", spoken: Text("\(rec.carbsG) grams carbs"), tint: AppColor.macroCarbs) {
                        recLabel(.carbs, "Carbs")
                    }
                    recChip("\(rec.fatG)", spoken: Text("\(rec.fatG) grams fat"), tint: AppColor.macroFat) {
                        recLabel(.fat, "Fat")
                    }
                }

                GlassButton(
                    title: isApplied ? "Applied" : "Use these targets",
                    icon: isApplied ? "checkmark.circle.fill" : "sparkles",
                    style: isApplied ? .secondary : .primary,
                    isFullWidth: true
                ) {
                    Haptics.impact(.soft)
                    apply(rec)
                }
                .disabled(isApplied)
            }
        }
    }

    private var recommendationSubtitle: Text {
        if adaptiveMaintenance != nil {
            return Text("Based on your measured expenditure + \(goalLabel) goal")
        }
        return hasPersonalStats
            ? Text("Based on your stats + \(goalLabel) goal")
            : Text("A \(goalLabel) starting point — add stats in Profile to personalize")
    }

    // MARK: - Expenditure

    /// What the recommendation is built on — the measured (adaptive) or
    /// formula expenditure — plus the switch that lets targets follow it.
    private func expenditureCard(_ estimate: AdaptiveTDEEEngine.Estimate) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Estimated expenditure: \(estimate.kcal) kcal")
                        .font(AppFont.headline)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textPrimary)
                        .contentTransition(.numericText())
                    expenditureSourceText(estimate)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                rowDivider

                Toggle(isOn: $useAdaptiveDraft) {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(AppColor.accentLight)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Adaptive targets")
                                .font(AppFont.subheadline)
                                .foregroundStyle(AppColor.textPrimary)
                            Text("Targets follow what you actually burn once there's enough data")
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .tint(AppColor.accentPrimary)
                // Only accepted recommendations are moved later, so a switch
                // that is on over custom numbers would otherwise do nothing
                // without saying so.
                if useAdaptiveDraft && !draftWillFollow {
                    Text("Your own numbers stay fixed. Tap Use these targets to let them follow your expenditure.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                rowDivider

                Toggle(isOn: $asksAboutIncomplete) {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "circle.dashed")
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(AppColor.accentLight)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Ask about incomplete days")
                                .font(AppFont.subheadline)
                                .foregroundStyle(AppColor.textPrimary)
                            Text("A day you mark as incomplete stays out of the expenditure")
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .tint(AppColor.accentPrimary)
                .accessibilityIdentifier("targets-ask-incomplete")
            }
        }
    }

    private func expenditureSourceText(_ estimate: AdaptiveTDEEEngine.Estimate) -> Text {
        switch estimate.source {
        case .adaptive:
            return Text("Adaptive, based on \(estimate.intakeDays) days of logged meals and weigh-ins")
        case .formula:
            return Text("Formula — log meals and weigh in for 2 weeks to switch to adaptive")
        }
    }

    /// Icon plus the macro's name, so the tile reads on first sight.
    private func recLabel(_ kind: MacroKind, _ name: LocalizedStringKey) -> some View {
        HStack(spacing: 3) {
            MacroIcon(kind, size: 12)
            Text(name)
                .font(AppFont.scaled(11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    /// `label` sits under the number: the unit for kcal, the macro icon
    /// for the three macros.
    private func recChip(_ value: String, spoken: Text, tint: Color, @ViewBuilder label: () -> some View) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(AppFont.scaled(16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.textPrimary)
            label()
                .foregroundStyle(tint.opacity(0.9))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.sm)
        .background {
            RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                .fill(tint.opacity(0.12))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    // MARK: - Goal presets

    /// Three one-tap goal presets. Each applies a ready-made calorie + macro
    /// split so a user who doesn't want to think about numbers can pick a
    /// goal and be done. The chip matching the recommendation is marked.
    private var presetsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Or pick a goal")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)

                HStack(spacing: Spacing.sm) {
                    ForEach(NutritionMath.Preset.allCases) { preset in
                        presetChip(preset)
                    }
                }
            }
        }
    }

    private func presetChip(_ preset: NutritionMath.Preset) -> some View {
        let phase = presetPhase(preset)
        let targets = NutritionMath.presetTargets(preset, for: bodyMetrics, maintenanceKcal: adaptiveMaintenance, phase: phase)
        let isSelected = matchesDraft(targets)
        // Only a chip whose numbers match the "Recommended for you" card
        // is flagged, so the screen never shows two different plans.
        let isRecommended = targets == recommended
        return Button {
            Haptics.impact(.soft)
            // With a pace picked, a chip switches its direction, so the
            // numbers stay the followed recommendation.
            if let phase { phaseDraft = phase }
            apply(targets)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: preset.icon)
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(isSelected ? AppColor.onAccent : AppColor.accentLight)
                Text(preset.title)
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(isSelected ? AppColor.onAccent : AppColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text("\(targets.calories)")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(isSelected ? AppColor.onAccent : AppColor.textSecondary)
                if isRecommended {
                    Text("Recommended")
                        .font(AppFont.badge)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(isSelected ? AppColor.onAccent : AppColor.accentLight)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.md)
            .background {
                RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                    .fill(isSelected ? AppColor.accentFill : AppColor.accentPrimary.opacity(0.10))
                    .overlay {
                        RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                            .strokeBorder(
                                isRecommended && !isSelected
                                    ? AppColor.accentLight.opacity(0.5)
                                    : .clear,
                                lineWidth: 1
                            )
                    }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRecommended
            ? Text("\(preset.title), \(targets.calories) kilocalories, recommended")
            : Text("\(preset.title), \(targets.calories) kilocalories"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The phase a preset chip stands for while a pace is picked: the
    /// drafted one in the same direction, else that direction's default.
    /// Nil without a pace, when chips keep the goal's percentages.
    private func presetPhase(_ preset: NutritionMath.Preset) -> DietPhase? {
        guard let phaseDraft else { return nil }
        let direction: DietPhase.Direction = switch preset {
        case .loseFat: .lose
        case .maintain: .maintain
        case .buildMuscle: .gain
        }
        return direction == phaseDraft.direction ? phaseDraft : DietPhase(direction: direction, updatedAt: Date())
    }

    // MARK: - Input cards

    private var caloriesCard: some View {
        GlassCard {
            inputRow(
                icon: .symbol("flame.fill"),
                tint: AppColor.macroCalories,
                title: "Calories",
                unit: "kcal",
                text: $calories,
                field: .calories
            )
        }
    }

    private var macrosCard: some View {
        GlassCard {
            VStack(spacing: 0) {
                inputRow(icon: .macro(.protein), tint: AppColor.macroProtein, title: "Protein", unit: "g", text: $protein, field: .protein)
                rowDivider
                inputRow(icon: .macro(.carbs), tint: AppColor.macroCarbs, title: "Carbs", unit: "g", text: $carbs, field: .carbs)
                rowDivider
                inputRow(icon: .macro(.fat), tint: AppColor.macroFat, title: "Fat", unit: "g", text: $fat, field: .fat)
                rowDivider
                inputRow(icon: .symbol("leaf.fill"), tint: AppColor.accentPrimary, title: "Fiber", unit: "g", text: $fiber, field: .fiber)
            }
        }
    }

    // MARK: - Checklist goals

    private var volumeUnit: MeasurementUnit { bodyMetrics.unit }

    /// Snaps only when the user steps, so a goal saved off the grid isn't
    /// rewritten just by opening the editor.
    private var waterGoalBinding: Binding<Double> {
        Binding(
            get: { goalsDraft.waterFluidOunces },
            set: { goalsDraft.waterFluidOunces = DailyChecklistGoals.snappedWater($0, for: volumeUnit) }
        )
    }

    private var waterGoalLabel: String {
        volumeUnit.volumeLabel(goalsDraft.waterFluidOunces, litreDigits: 1...2)
    }

    /// The water goal and the meals Today's checklist waits for, so a
    /// user who drinks 2 L or eats twice a day can still finish the day.
    private var checklistGoalsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Daily checklist")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)

                Stepper(
                    value: waterGoalBinding,
                    in: DailyChecklistGoals.waterRange(for: volumeUnit),
                    step: TodayChecklistEngine.glassFluidOunces(for: volumeUnit)
                ) {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "drop.fill")
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(AppColor.macroWater)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Water goal")
                                .font(AppFont.body)
                                .foregroundStyle(AppColor.textPrimary)
                            Text(verbatim: waterGoalLabel)
                                .font(AppFont.scaled(16, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(AppColor.textPrimary)
                                .contentTransition(.numericText())
                        }
                    }
                }
                .accessibilityValue(Text(verbatim: waterGoalLabel))

                rowDivider

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Meals to log")
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                    HStack(spacing: Spacing.sm) {
                        ForEach(TodayChecklistEngine.countableMeals) { meal in
                            mealChip(meal)
                        }
                    }
                }

                rowDivider

                SettingsToggleRow(
                    icon: "shippingbox",
                    title: "Offer to save leftovers",
                    subtitle: "After you log a recipe serving, save the rest as fridge boxes",
                    isOn: $offersLeftovers
                )
                .accessibilityIdentifier("targets-offer-leftovers")
            }
        }
    }

    private func mealChip(_ meal: MealCategory) -> some View {
        let isOn = goalsDraft.meals.contains(meal)
        // The last counted meal stays: a checklist with no meals can't fill.
        let isLocked = isOn && goalsDraft.meals.count == 1
        return Button {
            Haptics.selection()
            goalsDraft.meals = TodayChecklistEngine.countableMeals.filter {
                $0 == meal ? !isOn : goalsDraft.meals.contains($0)
            }
        } label: {
            Text(meal.displayName)
                .font(AppFont.chipText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isOn ? AppColor.onAccent : AppColor.textPrimary)
                .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                .background { chipBackground(isOn: isOn) }
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// The accent marks only the chosen chip; the rest sit on a neutral
    /// surface so every option doesn't read as selected.
    private func chipBackground(isOn: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
        return shape
            .fill(isOn ? AppColor.accentFill : AppColor.surfaceSecondary)
            .overlay { shape.strokeBorder(isOn ? Color.clear : AppColor.glassBorder, lineWidth: 0.5) }
    }

    private var rowDivider: some View {
        Divider()
            .overlay(AppColor.glassBorder)
            .padding(.vertical, Spacing.xs)
    }

    private func inputRow(
        icon: NutrientIcon,
        tint: Color,
        title: LocalizedStringKey,
        unit: LocalizedStringKey,
        text: Binding<String>,
        field: Field
    ) -> some View {
        VStack(alignment: .trailing, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: Spacing.iconCornerRadius, style: .continuous)
                        .fill(tint.opacity(0.18))
                        .frame(width: iconTileSide, height: iconTileSide)
                    NutrientIconView(icon: icon, size: 13)
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                Spacer(minLength: Spacing.sm)
                TextField("0", text: text)
                    .accessibilityLabel(Text(title))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(AppFont.scaled(16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
                    .focused($focusedField, equals: field)
                    .frame(maxWidth: fieldWidth)
                Text(unit)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .frame(width: unitWidth, alignment: .leading)
            }
            if value(for: field) == nil {
                Text(field == .calories ? "Enter 800–10,000 kcal" : "Enter 0–1,000 g")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.warning)
            }
        }
        .padding(.vertical, Spacing.xs)
        .contentShape(Rectangle())
        .onTapGesture { focusedField = field }
    }

    // MARK: - Logic

    private func hydrate() {
        // First open with no targets yet → seed the recommendation so the
        // screen opens pre-filled instead of all zeros.
        if initial == .zero {
            apply(recommended)
            return
        }
        calories = String(initial.calories)
        protein = String(initial.proteinG)
        carbs = String(initial.carbsG)
        fat = String(initial.fatG)
        fiber = String(initial.fiberG)
    }

    private func apply(_ targets: NutritionTargets) {
        AppAnimation.with(AppAnimation.springSmooth) {
            calories = String(targets.calories)
            protein = String(targets.proteinG)
            carbs = String(targets.carbsG)
            fat = String(targets.fatG)
            fiber = String(targets.fiberG)
        }
    }

    /// Whether Save keeps the drafted targets following the estimate.
    private var draftWillFollow: Bool {
        matchesDraft(recommended) || (matchesDraft(initial) && adaptive.followedTargets == initial)
    }

    private func matchesDraft(_ t: NutritionTargets) -> Bool {
        intValue(calories) == t.calories
            && intValue(protein) == t.proteinG
            && intValue(carbs) == t.carbsG
            && intValue(fat) == t.fatG
            && intValue(fiber) == t.fiberG
    }

    /// Lenient parse — an empty or mid-edit field reads as 0 for the live
    /// summary without blocking the keyboard.
    private func intValue(_ s: String) -> Int { Self.liveValue(s) }

    /// Clamped so the live macro→calorie maths (grams × 9) can never
    /// overflow `Int`, however many digits are typed or pasted.
    nonisolated static func liveValue(_ s: String) -> Int { min(max(Int(s) ?? 0, 0), 100_000) }

    /// The field's target, or nil when it is blank or out of range. A 0 kcal
    /// target would leave every ring permanently empty. Fiber is optional,
    /// so blank reads as no target.
    private func value(for field: Field) -> Int? {
        let text = switch field {
        case .calories: calories
        case .protein: protein
        case .carbs: carbs
        case .fat: fat
        case .fiber: fiber
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if field == .fiber && trimmed.isEmpty { return 0 }
        let range = field == .calories ? 800...10_000 : 0...1_000
        return Int(trimmed).flatMap { range.contains($0) ? $0 : nil }
    }

    private var fields: [String] { [calories, protein, carbs, fat, fiber] }

    private var hasChanges: Bool {
        fields != openedFields || useAdaptiveDraft != adaptive.isEnabled || goalsDraft != checklistGoals
            || changedPhase != nil
    }

    private var isValid: Bool {
        [Field.calories, .protein, .carbs, .fat, .fiber].allSatisfy { value(for: $0) != nil }
    }

    private func save() {
        guard
            let kcal = value(for: .calories),
            let p = value(for: .protein),
            let c = value(for: .carbs),
            let f = value(for: .fat),
            let fib = value(for: .fiber)
        else { return }
        // Remember an accepted recommendation so `refreshAdaptiveTargets`
        // may move it later; custom numbers opt out of auto-updates.
        let targets = NutritionTargets(calories: kcal, proteinG: p, carbsG: c, fatG: f, fiberG: fib)
        let setting = adaptive.saving(targets, over: initial, isEnabled: useAdaptiveDraft, recommended: recommended)
        onSave(targets, setting, goalsDraft, changedPhase)
    }
}

extension NutritionTargets {
    /// Soft default when the user hasn't computed or entered macro
    /// targets yet — the rings still render with sensible bounds
    /// instead of dividing by zero. Consumed by the meal-logging
    /// flow's "calories remaining" math and by the macro summary row.
    static let placeholder = NutritionTargets(
        calories: 2000,
        proteinG: 120,
        carbsG: 220,
        fatG: 60,
        fiberG: 30
    )

    /// Empty seed for the editor when no existing targets are stored.
    /// `fileprivate` would be tighter, but the editor's caller (now
    /// `HomeMealsSection`) lives in a different file, so this needs
    /// internal visibility.
    static let zero = NutritionTargets(
        calories: 0, proteinG: 0, carbsG: 0, fatG: 0, fiberG: 0
    )
}
