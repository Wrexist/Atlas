import SwiftUI

/// "Plan my day": a breakfast / lunch / dinner / snack plan built by
/// `MealPlanEngine` from the user's own foods, with totals against their
/// targets. Each meal logs to today's diary in one tap; Swap replaces
/// one meal, Regenerate the whole day. Slots already in today's diary,
/// from this sheet or anywhere else, stay as eaten and count toward the
/// targets, so nothing is planned or logged twice.
struct MealPlanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var dataStore
    @State private var foods: [MealPlanEngine.Food] = []
    @State private var outcome: MealPlanEngine.Outcome?
    /// Foods earlier plans in this sheet used, so Regenerate keeps moving
    /// to new ones until the library is exhausted.
    @State private var seenFoodIDs: Set<String> = []
    /// What "Log whole plan" just added, for its Undo.
    @State private var lastLoggedIDs: [UUID] = []
    @State private var isToastShowing = false
    @State private var toastID = 0
    @State private var toastMessage: LocalizedStringResource = "Plan logged"
    /// Days of this plan just put on the shopping list.
    @State private var addedDays: Int?
    @Environment(\.locale) private var locale

    private var targets: NutritionTargets {
        dataStore.profile.nutritionTargets ?? .placeholder
    }

    /// Today's diary, slot by slot.
    private var loggedToday: [MealPlanEngine.PlannedMeal] {
        MealPlanEngine.loggedMeals(in: dataStore.profile.mealHistory, on: Date(), calendar: .current)
    }

    private var loggedSlots: Set<MealCategory> { Set(loggedToday.map(\.slot)) }

    private var plan: MealPlanEngine.Plan? {
        if case .plan(let plan) = outcome { return plan }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if let plan {
                        planContent(plan)
                    } else if case .notEnoughFoods(let found) = outcome {
                        notEnoughFoods(found: found)
                    }
                    Text("Built from foods you've logged or saved. General guidance, not medical or dietetic advice.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.vertical, Spacing.lg)
                .readableContentWidth()
            }
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle("Plan my day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: regenerate) {
                        Label("Regenerate", systemImage: "arrow.clockwise")
                    }
                    .disabled(plan == nil)
                }
            }
            .overlay(alignment: .top) {
                SyncToast(
                    isShowing: $isToastShowing,
                    message: toastMessage,
                    autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                    action: .init(label: "Undo", perform: undoLogPlan),
                    presentationID: toastID
                )
                .padding(.top, Spacing.sm)
            }
            .task { build() }
        }
    }

    // MARK: - Plan

    private func planContent(_ plan: MealPlanEngine.Plan) -> some View {
        let loggedSlots = self.loggedSlots
        return VStack(alignment: .leading, spacing: Spacing.lg) {
            totals(plan)
            ForEach(plan.meals) { meal in
                MealPlanRow(
                    meal: meal,
                    isLogged: loggedSlots.contains(meal.slot),
                    onLog: { log(meal) },
                    onSwap: { swap(meal.slot) }
                )
            }
            PrimaryCTAButton(title: "Log whole plan", icon: "checkmark.circle.fill") {
                logWholePlan(plan)
            }
            .disabled(plan.meals.allSatisfy { loggedSlots.contains($0.slot) })
            shoppingListRow(plan)
        }
    }

    /// Puts what the plan needs on the shopping list, for the days picked;
    /// then opens the list.
    private func shoppingListRow(_ plan: MealPlanEngine.Plan) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: addedDays == nil ? "cart.fill" : "cart.fill.badge.plus")
                .font(AppFont.scaled(20, weight: .semibold))
                .foregroundStyle(AppColor.accentLight)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Shopping list")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                Group {
                    if addedDays == 1 {
                        Text("Added for 1 day, sorted by aisle")
                    } else if let addedDays {
                        Text("Added for \(addedDays) days, sorted by aisle")
                    } else {
                        Text("Everything this plan needs, for the days you pick")
                    }
                }
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Spacing.sm)
            if addedDays != nil {
                NavigationLink {
                    ShoppingListView()
                } label: {
                    Text("Open")
                        .font(AppFont.chipText)
                        .foregroundStyle(AppColor.accentLight)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.xs)
                        .glassControl(.capsule)
                        .minimumHitArea()
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.94))
            } else {
                Menu {
                    ForEach([1, 3, 7], id: \.self) { days in
                        Button {
                            addToShoppingList(plan, days: days)
                        } label: {
                            if days == 1 {
                                Text("For 1 day")
                            } else {
                                Text("For \(days) days")
                            }
                        }
                    }
                } label: {
                    Text("Add")
                        .font(AppFont.chipText)
                        .foregroundStyle(AppColor.accentLight)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.xs)
                        .glassControl(.capsule)
                        .minimumHitArea()
                }
                .accessibilityLabel("Add to shopping list")
            }
        }
        .padding(Spacing.md)
        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
        .appAnimation(AppAnimation.springSnappy, value: addedDays)
    }

    /// Lunches the prepped boxes cover and what the fridge holds are left
    /// off, so nothing at home is bought twice.
    private func addToShoppingList(_ plan: MealPlanEngine.Plan, days: Int) {
        let now = Date()
        let prep = WeeklyPrepStore.shared
        let boxLunches = WeeklyPrepEngine.lunchesCovered(
            by: prep.boxes,
            recipes: prep.recipes,
            days: days,
            schedule: dataStore.profile.workSchedule?.planning(.prep),
            now: now,
            calendar: .current
        )
        let items = GroceryListEngine.ingredients(from: plan, days: days, boxLunches: boxLunches, locale: locale).map {
            (name: $0.name, quantity: ShoppingQuantity(amount: $0.amount, unit: $0.unit))
        }
        ShoppingListStore.shared.add(items, origin: .mealPlan, held: FridgeStore.shared.heldAmounts(now: now), now: now)
        addedDays = days
        Haptics.success()
    }

    private func totals(_ plan: MealPlanEngine.Plan) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            totalRow(
                title: "Calories",
                value: Text("\(plan.calories) / \(plan.targetCalories) kcal"),
                progress: Double(plan.calories) / Double(max(1, plan.targetCalories)),
                gradient: nil
            )
            totalRow(
                title: "Protein",
                value: Text("\(plan.proteinG) / \(plan.targetProteinG) g"),
                progress: Double(plan.proteinG) / Double(max(1, plan.targetProteinG)),
                gradient: [AppColor.macroProtein, AppColor.macroProteinLight]
            )
            Label(statusText(plan), systemImage: isOnTarget(plan) ? "checkmark.seal.fill" : "exclamationmark.circle")
                .font(AppFont.subheadline)
                .foregroundStyle(isOnTarget(plan) ? AppColor.positive : AppColor.warning)
            if dataStore.profile.nutritionTargets == nil {
                Text("Using default targets. Set your own with Edit targets on the Meals tab.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private func totalRow(title: LocalizedStringKey, value: Text, progress: Double, gradient: [Color]?) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text(title)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                Spacer(minLength: 0)
                value
                    .font(AppFont.headline)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
            }
            GlassProgressBar(progress: progress, gradient: gradient)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func isOnTarget(_ plan: MealPlanEngine.Plan) -> Bool {
        plan.isWithinCalorieTolerance && plan.meetsProtein
    }

    private func statusText(_ plan: MealPlanEngine.Plan) -> String {
        if isOnTarget(plan) {
            return String(localized: "On target for calories and protein")
        }
        if !plan.isWithinCalorieTolerance {
            let percent = abs(plan.calorieDeviation).formatted(.percent.precision(.fractionLength(0)))
            return plan.calorieDeviation > 0
                ? String(localized: "\(percent) over your calories — your foods run large")
                : String(localized: "\(percent) under your calories — add bigger meals to My Foods")
        }
        return String(localized: "\(plan.targetProteinG - plan.proteinG) g short on protein — save a protein-rich food to plan around")
    }

    private func notEnoughFoods(found: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Image(systemName: "fork.knife.circle")
                .font(AppFont.scaled(40, weight: .semibold, relativeTo: .largeTitle))
                .foregroundStyle(AppColor.accentLight)
                .accessibilityHidden(true)
            Text("Log a few more foods first")
                .font(AppFont.title3)
                .foregroundStyle(AppColor.textPrimary)
            Text("Plans are built from what you already eat. Log or save at least \(MealPlanEngine.minimumFoods) different foods — you have \(found) so far.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    // MARK: - Actions

    private func build() {
        let profile = dataStore.profile
        foods = MealPlanEngine.foods(customFoods: profile.customFoods, mealHistory: profile.mealHistory, now: Date())
        outcome = MealPlanEngine.generate(targets: targets, foods: foods, pinned: loggedToday)
        seenFoodIDs = plan?.foodIDs ?? []
    }

    private func regenerate() {
        guard let current = plan else { return }
        seenFoodIDs.formUnion(current.foodIDs)
        // Every food has had a turn: start the rotation over from here.
        if seenFoodIDs.count >= foods.count { seenFoodIDs = current.foodIDs }
        AppAnimation.with(AppAnimation.springSnappy) {
            outcome = MealPlanEngine.generate(targets: targets, foods: foods, avoiding: seenFoodIDs, pinned: loggedToday)
            addedDays = nil
        }
        Haptics.selection()
    }

    private func swap(_ slot: MealCategory) {
        guard let current = plan else { return }
        AppAnimation.with(AppAnimation.springSnappy) {
            outcome = .plan(MealPlanEngine.swapping(slot, in: current, foods: foods, targets: targets, fixed: loggedSlots))
            addedDays = nil
        }
        Haptics.selection()
    }

    private func log(_ meal: MealPlanEngine.PlannedMeal) {
        guard !loggedSlots.contains(meal.slot) else { return }
        let entry = meal.entry(at: Date())
        dataStore.logMealEntry(entry)
        Haptics.success()
        presentUndo(for: [entry.id], message: "\(meal.slot.displayName) logged")
    }

    private func logWholePlan(_ plan: MealPlanEngine.Plan) {
        let logged = loggedSlots
        let entries = plan.meals.filter { !logged.contains($0.slot) }.map { $0.entry(at: Date()) }
        guard !entries.isEmpty else { return }
        // A single meal logged just before still has its Undo on screen;
        // fold it in so "Plan logged" takes back every meal it names.
        let pending = isToastShowing ? lastLoggedIDs : []
        for entry in entries { dataStore.logMealEntry(entry) }
        Haptics.success()
        presentUndo(for: pending + entries.map(\.id), message: "Plan logged")
    }

    /// One toast for single and whole-plan logs; Undo takes back exactly
    /// the meals in `ids`.
    private func presentUndo(for ids: [UUID], message: LocalizedStringResource) {
        lastLoggedIDs = ids
        toastMessage = message
        toastID += 1
        AppAnimation.with(AppAnimation.toast) { isToastShowing = true }
    }

    private func undoLogPlan() {
        let ids = lastLoggedIDs
        lastLoggedIDs = []
        AppAnimation.with(AppAnimation.springSnappy) {
            for id in ids { dataStore.unlogMealEntry(id: id) }
        }
        Haptics.impact(.light)
    }
}

private struct MealPlanRow: View {
    let meal: MealPlanEngine.PlannedMeal
    let isLogged: Bool
    let onLog: () -> Void
    let onSwap: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At accessibility sizes the buttons move under the meal, so the
    /// food name keeps the full row width instead of a sliver of it.
    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
        layout {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Label(meal.slot.displayName, systemImage: meal.slot.icon)
                    .font(AppFont.eyebrow)
                    .textCase(.uppercase)
                    .foregroundStyle(meal.slot.tint)
                Text(meal.food.name)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(2)
                Text("\(portionText) · \(meal.calories) kcal · \(meal.proteinG) g protein")
                    .font(AppFont.caption2)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            actions
        }
        .padding(Spacing.md)
        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
    }

    private var actions: some View {
        HStack(spacing: Spacing.md) {
            Button(action: onSwap) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.accentLight)
                    .opacity(isLogged ? 0.35 : 1)
                    .minimumHitArea()
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.9))
            // A logged meal is in the diary; swapping it would plan the
            // slot a second time.
            .disabled(isLogged)
            .accessibilityLabel("Swap \(meal.slot.displayName)")
            GlassButton(
                title: isLogged ? "Logged" : "Log",
                icon: isLogged ? "checkmark" : "plus",
                style: isLogged ? .ghost : .secondary,
                action: onLog
            )
            .disabled(isLogged)
            .accessibilityLabel(isLogged ? "\(meal.food.name) logged" : "Log \(meal.food.name)")
        }
    }

    private var portionText: String {
        let amount = meal.portion.formatted(.number.precision(.fractionLength(0...2)))
        if let serving = meal.food.servingLabel {
            return "\(amount) × \(serving)"
        }
        return meal.portion == 1
            ? String(localized: "usual portion")
            : String(localized: "\(amount) × usual portion")
    }
}
