import SwiftUI

/// Edit-or-delete sheet for an existing `MealEntry`. Reached from
/// `TodaysMealsCard` by tapping a row. Allows full edit of every
/// field that matters — category, macros, time. Previously only the
/// category was editable, with footer copy that told the user to
/// delete + re-log for macro fixes; but the re-log lands in *today's*
/// bucket (audit Meals MED 9), so a user trying to fix yesterday's
/// entry would silently move it to today. Full edit closes that loop.
struct MealEntryEditorSheet: View {
    // Number fields and unit labels hold scaling text, so their widths
    // scale with Dynamic Type instead of clipping "kcal" or "2500".
    @ScaledMetric(relativeTo: .body) private var fieldWidth: CGFloat = 100
    @ScaledMetric(relativeTo: .caption2) private var unitWidth: CGFloat = 32
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The summary's icon tile grows with its body-scaled glyph.
    @ScaledMetric(relativeTo: .body) private var summaryIconSide: CGFloat = 44
    let initial: MealEntry
    let onSave: (MealEntry) -> Void
    let onDelete: (UUID) -> Void
    let onCancel: () -> Void

    @State private var category: MealCategory
    @State private var name: String
    @State private var components: [MealFoodComponent]?
    /// The foods the portion chips scale: as logged, minus removed and
    /// plus added foods, so ×2 never brings back a food you took out.
    @State private var baseComponents: [MealFoodComponent]?
    @State private var editingComponent: MealFoodComponent?
    @State private var addingFood = false
    @State private var calories: String
    @State private var proteinG: String
    @State private var carbsG: String
    @State private var fatG: String
    @State private var date: Date
    /// The macros the sheet last filled in itself (as logged, a portion
    /// chip, or a re-weighed food). Typed values that differ no longer
    /// match `components`, so those are dropped on save.
    @State private var appliedMacros: LoggableMeal
    @FocusState private var focusedField: MacroField?

    private enum MacroField: Hashable {
        case name, calories, protein, carbs, fat
    }

    /// Portion multipliers applied to the entry as originally logged.
    /// ×1 resets a scaled or hand-edited entry.
    private static let portionFactors: [Double] = [0.5, 1, 1.5, 2]

    init(
        initial: MealEntry,
        onSave: @escaping (MealEntry) -> Void,
        onDelete: @escaping (UUID) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.initial = initial
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        _category = State(initialValue: initial.category)
        _name = State(initialValue: initial.name)
        _components = State(initialValue: initial.components)
        _baseComponents = State(initialValue: initial.components)
        _calories = State(initialValue: String(initial.calories))
        _proteinG = State(initialValue: String(initial.proteinG))
        _carbsG = State(initialValue: String(initial.carbsG))
        _fatG = State(initialValue: String(initial.fatG))
        _date = State(initialValue: initial.date)
        _appliedMacros = State(initialValue: LifestyleDataLogic.scaledMacros(of: initial, by: 1))
    }

    /// The typed macros, or nil while any field is blank, not a whole
    /// number, or out of range.
    private var editedMacros: LoggableMeal? {
        guard
            let kcal = MacroInput.parse(calories),
            let protein = MacroInput.parse(proteinG),
            let carbs = MacroInput.parse(carbsG),
            let fat = MacroInput.parse(fatG)
        else { return nil }
        return LoggableMeal(calories: kcal, proteinG: protein, carbsG: carbs, fatG: fat)
    }

    /// Typed macros on a meal of several foods can't be spread back
    /// over them, so saving drops the food list; say so before it does.
    private var dropsFoodList: Bool {
        guard let editedMacros, let components, components.count > 1 else { return false }
        return editedMacros != appliedMacros
    }

    private var originalMacros: LoggableMeal {
        LifestyleDataLogic.scaledMacros(of: initial, by: 1)
    }

    private var hasChanges: Bool {
        category != initial.category
            || components != initial.components
            || name.trimmingCharacters(in: .whitespacesAndNewlines) != initial.name
            || editedMacros != originalMacros
            || !Calendar.current.isDate(date, equalTo: initial.date, toGranularity: .minute)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.lg) {
                    summaryCard
                    GlassCard {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text("Meal name").font(AppFont.caption2)
                                .foregroundStyle(AppColor.textSecondary)
                            TextField("Meal name", text: $name)
                                .textInputAutocapitalization(.words)
                                .focused($focusedField, equals: .name)
                                .accessibilityLabel("Meal name")
                        }
                    }
                    MealCategoryPicker(selection: $category)
                    if let components, !components.isEmpty {
                        foodsCard(components)
                    }
                    macrosCard
                    if let components, !components.isEmpty {
                        NutritionFactsCard(components: components)
                    }
                    deleteButton
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.md)
                .padding(.bottom, Spacing.xxxxl)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(AppColor.background)
            .navigationTitle("Edit meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges, onCancel: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: commit)
                        .disabled(!hasChanges || editedMacros == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
            .sheet(item: $editingComponent) { component in
                FoodPortionEditor(
                    component: component,
                    isDrink: component.isDrink == true,
                    range: MealScannerService.itemGramRange
                ) { grams in
                    setGrams(grams, of: component.id)
                }
            }
            .sheet(isPresented: $addingFood) {
                ReplaceScannedFoodSheet(purpose: .add) { product, grams in
                    addFood(product, grams: grams)
                }
            }
        }
        .interactiveDismissDisabled(hasChanges)
    }

    private var summaryCard: some View {
        GlassCard {
            HStack(spacing: Spacing.md) {
                Image(systemName: category.icon)
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(category.tint)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: summaryIconSide, height: summaryIconSide)
                    .background {
                        RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                            .fill(category.tint.opacity(0.18))
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? initial.name : name)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(2)
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: initial.source.icon)
                            .font(AppFont.scaled(11))
                            .foregroundStyle(AppColor.textSecondary)
                        Text(date, format: .dateTime.hour().minute())
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                        // `sourceID` may point to a custom food the
                        // user has since deleted, or an OFF barcode
                        // that's been evicted from the cache. The
                        // entry remains valid — we just rely on
                        // `entry.name` for display rather than trying
                        // to dereference the source. No "Re-log this"
                        // shortcut here for the same reason.
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var macrosCard: some View {
        GlassCard(tinted: true) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Macros & time")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                Divider().overlay(AppColor.glassBorder)
                portionChips
                macroField(label: "Calories", unit: "kcal", text: $calories, field: .calories)
                macroField(label: "Protein",  unit: "g",    text: $proteinG, field: .protein)
                macroField(label: "Carbs",    unit: "g",    text: $carbsG,   field: .carbs)
                macroField(label: "Fat",      unit: "g",    text: $fatG,     field: .fat)
                if editedMacros == nil {
                    Text("Enter whole numbers from 0 to 100,000 in every field.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.warning)
                } else if dropsFoodList {
                    Text("Saving typed values removes the food list, fiber, sugar and vitamins from this meal.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.warning)
                }
                Divider().overlay(AppColor.glassBorder)
                DatePicker("Logged at", selection: $date, in: dateRange, displayedComponents: [.date, .hourAndMinute])
                    .font(AppFont.subheadline)
            }
        }
    }

    /// Bounds the date picker so a fat-fingered scroll can't backdate an
    /// entry to 1900 and pollute all-time aggregates. Floors at one year
    /// ago, or the entry's own date if it's somehow older (so editing an
    /// old entry doesn't clamp its selection out of range).
    private var dateRange: ClosedRange<Date> {
        let oneYearAgo = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? initial.date
        return min(oneYearAgo, initial.date)...Date()
    }

    /// ×0.5 … ×2 of the entry as logged. Scaling always starts from
    /// the original values, so tapping ×2 then ×1.5 means 1.5 portions,
    /// not three. The chip matching the current fields reads as active.
    private var portionChips: some View {
        labelledRow {
            Text("Portion")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        } content: {
            HStack(spacing: Spacing.xs) {
                ForEach(Self.portionFactors, id: \.self) { factor in
                    portionChip(factor)
                }
            }
        }
    }

    /// What a chip sets: the meal as logged, scaled, while its food list
    /// is untouched; otherwise the current foods' own totals, scaled.
    private func portionTarget(_ factor: Double) -> (macros: LoggableMeal, components: [MealFoodComponent]?) {
        guard let baseComponents, baseComponents != initial.components else {
            return (LifestyleDataLogic.scaledMacros(of: initial, by: factor),
                    initial.components.map { MealFoodEditEngine.scaled($0, by: factor) })
        }
        let scaled = MealFoodEditEngine.scaled(baseComponents, by: factor)
        return (MealFoodComponent.totals(scaled) ?? LifestyleDataLogic.scaledMacros(of: initial, by: factor), scaled)
    }

    private func portionChip(_ factor: Double) -> some View {
        let target = portionTarget(factor)
        let isActive = editedMacros == target.macros
        let label = "×" + factor.formatted(.number.precision(.fractionLength(0...1)))
        return Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.quick) {
                apply(target.macros)
                components = target.components
            }
        } label: {
            Text(label)
                .font(AppFont.scaled(13, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isActive ? AppColor.onAccent : AppColor.textPrimary)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, 6)
                .background {
                    Capsule().fill(isActive ? AppColor.accentFill : AppColor.surfaceSecondary.opacity(0.6))
                }
                .minimumHitArea()
        }
        .buttonStyle(.plain)
        // Spoken without the "×" sign, which VoiceOver reads as
        // "multiplication sign".
        .accessibilityLabel(Text("\(factor.formatted(.number.precision(.fractionLength(0...1)))) times the portion"))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func foodsCard(_ components: [MealFoodComponent]) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Foods & portions").font(AppFont.headline)
                Text("Macros update as you change the foods.")
                    .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                ForEach(components) { component in
                    MealFoodRow(
                        component: component,
                        canRemove: components.count > 1,
                        onChange: { setGrams($0, of: component.id) },
                        onExact: { editingComponent = component },
                        onRemove: { removeFood(component.id) }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
                Button {
                    addingFood = true
                } label: {
                    Label("Add food", systemImage: "plus")
                        .font(AppFont.scaled(13, weight: .semibold))
                        .foregroundStyle(AppColor.accentPrimary)
                        .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("meal-food-add")
            }
        }
    }

    private func setGrams(_ grams: Double, of id: String) {
        guard let index = components?.firstIndex(where: { $0.id == id }) else { return }
        components?[index].grams = grams
        applyFoodTotals()
    }

    private func removeFood(_ id: String) {
        Haptics.selection()
        AppAnimation.with(AppAnimation.springSnappy) {
            components?.removeAll { $0.id == id }
            baseComponents?.removeAll { $0.id == id }
        }
        applyFoodTotals()
    }

    private func addFood(_ product: ScannedProduct, grams: Double) {
        let food = MealFoodEditEngine.component(from: product, grams: grams)
        AppAnimation.with(AppAnimation.springSnappy) {
            components = (components ?? []) + [food]
            baseComponents = (baseComponents ?? []) + [food]
        }
        applyFoodTotals()
    }

    private func applyFoodTotals() {
        if let components, let total = MealFoodComponent.totals(components) { apply(total) }
    }

    private func apply(_ macros: LoggableMeal) {
        appliedMacros = macros
        calories = String(macros.calories)
        proteinG = String(macros.proteinG)
        carbsG = String(macros.carbsG)
        fatG = String(macros.fatG)
    }

    private func macroField(
        label: LocalizedStringKey,
        unit: String,
        text: Binding<String>,
        field: MacroField
    ) -> some View {
        labelledRow {
            Text(label)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        } content: {
            macroInput(label: label, unit: unit, text: text, field: field)
        }
    }

    private func macroInput(
        label: LocalizedStringKey,
        unit: String,
        text: Binding<String>,
        field: MacroField
    ) -> some View {
        HStack {
            TextField("0", text: text)
                .accessibilityLabel(Text(label))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .focused($focusedField, equals: field)
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .frame(maxWidth: fieldWidth)
                .frame(minHeight: Spacing.minimumHitTarget)
            Text(unit)
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: unitWidth, alignment: .leading)
        }
    }

    /// Label and control side by side; at accessibility sizes the label
    /// goes above, so neither breaks mid-word ("Por-tion", "Calo-ries").
    private func labelledRow<Label: View, Content: View>(
        @ViewBuilder label: () -> Label,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(spacing: Spacing.xs))
        return layout {
            label()
            Spacer(minLength: Spacing.xs)
            content()
        }
    }

    private var deleteButton: some View {
        GlassButton(
            title: "Delete this entry",
            icon: "trash",
            style: .destructive,
            isFullWidth: true
        ) {
            // No confirm: the diary's toast offers Undo.
            onDelete(initial.id)
        }
    }

    private func commit() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let macros = editedMacros, !trimmedName.isEmpty else { return }
        var updated = initial
        updated.name = trimmedName
        updated.components = Self.savedComponents(components, typed: macros, applied: appliedMacros)
        updated.category = category
        updated.calories = macros.calories
        updated.proteinG = macros.proteinG
        updated.carbsG = macros.carbsG
        updated.fatG = macros.fatG
        updated.date = date
        onSave(updated)
    }

    /// The foods to keep with the saved entry. Values the sheet filled in
    /// itself still match them. Typed values rescale a single food, so its
    /// fibre, sugar, micronutrients, drink flag and grams survive; several
    /// foods can't be split back, so the list is dropped.
    nonisolated static func savedComponents(
        _ components: [MealFoodComponent]?, typed: LoggableMeal, applied: LoggableMeal
    ) -> [MealFoodComponent]? {
        guard typed != applied else { return components }
        guard let components, components.count == 1 else { return nil }
        let asFilled = LoggableMeal(
            calories: applied.calories, proteinG: applied.proteinG, carbsG: applied.carbsG,
            fatG: applied.fatG, components: components
        )
        return EditNutritionSheet.corrected(
            asFilled, calories: typed.calories, proteinG: typed.proteinG, carbsG: typed.carbsG, fatG: typed.fatG
        ).components
    }
}
