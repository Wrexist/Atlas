import SwiftUI

/// The day's deeper numbers: protein per kilo and per eating occasion,
/// the energy split, fibre density and how much rests on label data.
/// Collapsed to one line by default so the meals screen stays calm.
struct DailyNutritionAnalysisCard: View {
    let entries: [MealEntry]
    let weightKg: Double?

    @AppStorage("meals.analysisExpanded") private var isExpanded = false

    static func hasData(_ entries: [MealEntry]) -> Bool {
        NutritionAnalysisEngine.energySplit(entries) != nil
    }

    var body: some View {
        let protein = NutritionAnalysisEngine.protein(entries, weightKg: weightKg)
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                header(protein: protein)
                if isExpanded {
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        if let protein { proteinSection(protein) }
                        if let split = NutritionAnalysisEngine.energySplit(entries) { splitSection(split) }
                        if let fibre = NutritionAnalysisEngine.fibreDensity(entries) { fibreSection(fibre) }
                        if let basis = NutritionAnalysisEngine.dataBasis(entries) { basisSection(basis) }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Header

    private func header(protein: NutritionAnalysisEngine.Protein?) -> some View {
        Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.settle) { isExpanded.toggle() }
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.accentPrimary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Nutrition analysis")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(summary(protein))
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .multilineTextAlignment(.leading)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(AppFont.scaled(11, weight: .bold))
                    .foregroundStyle(AppColor.accentLight)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
    }

    private func summary(_ protein: NutritionAnalysisEngine.Protein?) -> String {
        guard let protein else { return String(localized: "Protein, energy split, fiber and data") }
        return String(localized: "\(Self.decimal(protein.perKg)) g/kg protein · \(protein.occasionsHittingDose) of \(protein.occasions.count) meals at the dose")
    }

    // MARK: - Sections

    private func proteinSection(_ protein: NutritionAnalysisEngine.Protein) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            sectionTitle("Protein")
            DayNutrientRow(title: "Per kg body weight", value: "\(Self.decimal(protein.perKg)) g/kg")
            DayNutrientRow(title: "Dose per meal", value: "\(protein.doseG) g")
            DayNutrientRow(title: "Meals at the dose", value: "\(protein.occasionsHittingDose) / \(protein.occasions.count)")
            if let gap = protein.longestGapBetweenDoses {
                DayNutrientRow(
                    title: "Longest gap between doses",
                    value: Duration.seconds(gap).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
                )
            }
            footnote(Text("With strength training, gains level off around 1.6 g/kg a day (Morton 2018). The dose is 0.4 g/kg per meal (Schoenfeld & Aragon 2018); meals logged within 45 minutes count as one."))
        }
    }

    private func splitSection(_ split: NutritionAnalysisEngine.EnergySplit) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            sectionTitle("Energy split")
            EnergySplitBar(split: split)
            DayNutrientRow(title: "Protein", value: Self.percent(split.protein), swatch: AppColor.macroProtein)
            DayNutrientRow(title: "Carbs", value: Self.percent(split.carbs), swatch: AppColor.macroCarbs)
            DayNutrientRow(title: "Fat", value: Self.percent(split.fat), swatch: AppColor.macroFat)
            footnote(Text("Share of the energy in protein, carbs and fat. Reference: carbs 45–60%, fat 25–40% (NNR 2023). Protein follows your own goal."))
        }
    }

    private func fibreSection(_ fibre: NutritionAnalysisEngine.FibreDensity) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            sectionTitle("Fiber density")
            DayNutrientRow(title: "Per 1000 kcal", value: "\(Self.decimal(fibre.gramsPer1000Kcal)) g")
            footnote(fibre.missingFoods > 0
                ? Text("Reference: at least 12.5 g (NNR 2023). Based on \(fibre.countedFoods) of \(fibre.countedFoods + fibre.missingFoods) foods.")
                : Text("Reference: at least 12.5 g (NNR 2023)."))
        }
    }

    private func basisSection(_ basis: [NutritionAnalysisEngine.Basis: Double]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            sectionTitle("Data basis")
            let percents = NutritionAnalysisEngine.wholePercents(basis)
            ForEach(NutritionAnalysisEngine.Basis.allCases.filter { basis[$0] != nil }, id: \.self) { kind in
                DayNutrientRow(title: kind.title, value: Self.percent(Double(percents[kind] ?? 0) / 100))
            }
            footnote(Text("Share of the day's kcal by where the numbers came from."))
        }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppFont.subheadline.weight(.semibold))
            .foregroundStyle(AppColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    private func footnote(_ text: Text) -> some View {
        text
            .font(AppFont.caption2)
            .foregroundStyle(AppColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    private static func percent(_ share: Double) -> String {
        share.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// Protein, carbs and fat as one bar, each segment as wide as its share
/// of the energy, in the macro colours used across Meals.
private struct EnergySplitBar: View {
    let split: NutritionAnalysisEngine.EnergySplit

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 2) {
                segment(AppColor.macroProtein, share: split.protein, width: proxy.size.width)
                segment(AppColor.macroCarbs, share: split.carbs, width: proxy.size.width)
                segment(AppColor.macroFat, share: split.fat, width: proxy.size.width)
            }
        }
        .frame(height: 8)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func segment(_ color: Color, share: Double, width: CGFloat) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: max(0, (width - 4) * share))
    }
}

private extension NutritionAnalysisEngine.Basis {
    var title: LocalizedStringKey {
        switch self {
        case .label:    "Label or barcode"
        case .ownFood:  "My Foods"
        case .estimate: "AI estimate"
        case .manual:   "Entered manually"
        }
    }
}
