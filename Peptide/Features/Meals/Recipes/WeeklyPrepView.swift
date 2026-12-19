import SwiftUI

/// "Weekly prep": this week's meal-prep dishes, as many as its shifts
/// need, one shopping list for all, the prep-day checklist in cooking
/// order, and the boxes waiting in the fridge and freezer with the day
/// each should be eaten by.
struct WeeklyPrepView: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var prep = WeeklyPrepStore.shared
    @State private var pantry = PantryStore.shared
    @State private var shopping = ShoppingListStore.shared
    @State private var picker: DishPickerTarget?
    @State private var isToastShowing = false
    @State private var toastMessage: LocalizedStringResource = ""
    @State private var toastUndo: ToastUndo?
    @State private var toastID = 0

    /// What the toast's Undo takes back.
    private enum ToastUndo {
        case meal(UUID)
        case prep
        case dishes([PrepDish])
        case batch(PrepBoxBatch)
        case box(PrepBoxBatch)
        case frozen(PrepBoxBatch)
    }

    private var calendar: Calendar { .current }

    /// The work schedule when it sizes the prep.
    private var prepSchedule: WorkSchedule? {
        dataStore.profile.workSchedule?.planning(.prep)
    }

    var body: some View {
        let now = Date()
        let plan = prep.plan(now: now, calendar: calendar)
        let boxes = prep.visibleBoxes(now: now, calendar: calendar)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    header(plan: plan, now: now)
                    if let lastWeek = prep.lastWeekDishes(schedule: prepSchedule, now: now, calendar: calendar) {
                        sameAsLastWeek(lastWeek)
                    }
                }
                workdaysNote(plan: plan, now: now)
                if plan.dishes.isEmpty {
                    emptyState
                } else {
                    dishCards(plan: plan)
                    if let preppedAt = plan.preppedAt {
                        preppedNote(preppedAt)
                    } else {
                        prepShopping(plan: plan)
                            .scrollReveal()
                        PrepDayCard(
                            tasks: WeeklyPrepEngine.prepTasks(for: plan.dishes, recipes: prep.recipes),
                            recipes: prep.recipes,
                            done: plan.doneTasks,
                            showsDish: plan.dishes.count > 1,
                            toggle: toggleTask,
                            finish: finishPrep
                        )
                        .scrollReveal()
                    }
                }
                if !boxes.isEmpty {
                    PrepBoxesCard(
                        boxes: boxes,
                        recipes: prep.recipes,
                        now: now,
                        eat: eat,
                        freeze: freeze,
                        discard: discard,
                        discardAll: discardAll
                    )
                    .scrollReveal()
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.xxxxl)
            .readableContentWidth()
        }
        .background(AppColor.background.ignoresSafeArea())
        .navigationTitle("Weekly prep")
        // The week's ingredients follow the plan onto the shopping list.
        .onChange(of: prep.plan(calendar: calendar), initial: true) {
            shopping.syncWeeklyPrep(prep, locale: locale, calendar: calendar)
        }
        .navigationBarTitleDisplayMode(.large)
        .overlay(alignment: .top) {
            SyncToast(
                isShowing: $isToastShowing,
                message: toastMessage,
                autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                action: .init(label: "Undo", perform: undo),
                presentationID: toastID
            )
            .padding(.top, Spacing.sm)
        }
        .closesSheetsForRouting(isPresenting: picker != nil) { picker = nil }
        .sheet(item: $picker) { target in
            PrepDishPicker(
                recipes: prep.ranked(context: context(now: Date())),
                planned: Set(plan.recipeIDs),
                choose: { choose($0, for: target) }
            )
            .liquidGlassPresentation()
        }
    }

    // MARK: - Header

    /// From Friday a prep cooks for the week after, so the header names
    /// that week.
    private func header(plan: PrepWeek, now: Date) -> some View {
        let fedWeek = WeeklyPrepEngine.fedWeekStart(for: now, calendar: calendar)
        let feedsNextWeek = fedWeek != WeeklyPrepEngine.weekStart(for: now, calendar: calendar)
        return HomeSectionHeader(
            eyebrow: "Week \(WeeklyPrepEngine.weekNumber(for: fedWeek, calendar: calendar))",
            title: feedsNextWeek ? "Next week's boxes" : "This week's boxes"
        ) {
            if !plan.dishes.isEmpty && plan.preppedAt == nil {
                capsuleButton("Suggest again", systemImage: "wand.and.stars", action: suggest)
            }
        }
    }

    private func capsuleButton(
        _ title: LocalizedStringKey,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(AppFont.chipText)
                .foregroundStyle(AppColor.accentLight)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm)
                .glassControl(.capsule)
                .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.95))
    }

    /// Plans last week's dishes again in one tap, named beside the button
    /// so it's clear what comes back.
    private func sameAsLastWeek(_ dishes: [PrepDish]) -> some View {
        let names = dishes.compactMap { prep.recipes[$0.recipeID]?.displayName(locale: locale) }
        // At accessibility sizes the dish names go under the button
        // rather than squeezing it.
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
        return layout {
            capsuleButton("Same as last week", systemImage: "arrow.uturn.backward", action: repeatLastWeek)
                .layoutPriority(1)
                .accessibilityHint(Text(names.joined(separator: ", ")))
                .accessibilityIdentifier("prep-same-as-last-week")
            Text(names.joined(separator: " · "))
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(stacked ? 3 : 1)
                .truncationMode(.tail)
                .accessibilityHidden(true)
        }
        .transition(.opacity)
    }

    /// The workdays of the week the boxes feed against the boxes planned,
    /// so a busy week gets a lunch box for every shift. From Friday a prep
    /// cooks for the week after (`WeeklyPrepEngine.fedWeekStart`).
    @ViewBuilder
    private func workdaysNote(plan: PrepWeek, now: Date) -> some View {
        let fedWeek = WeeklyPrepEngine.fedWeekStart(for: now, calendar: calendar)
        let feedsNextWeek = fedWeek != WeeklyPrepEngine.weekStart(for: now, calendar: calendar)
        let workdays = WeeklyPrepEngine.boxesNeeded(for: now, schedule: prepSchedule, calendar: calendar)
        let boxes = plan.dishes.reduce(0) { $0 + $1.servings }
        if workdays > 0, !plan.dishes.isEmpty {
            Label {
                switch (feedsNextWeek, boxes >= workdays) {
                case (false, true):
                    Text("\(workdays) workdays this week, and \(boxes) boxes cover a lunch for each.")
                case (false, false):
                    Text("\(workdays) workdays this week but \(boxes) boxes. Add servings to cover every lunch.")
                case (true, true):
                    Text("\(workdays) workdays next week, and \(boxes) boxes cover a lunch for each.")
                case (true, false):
                    Text("\(workdays) workdays next week but \(boxes) boxes. Add servings to cover every lunch.")
                }
            } icon: {
                Image(systemName: "briefcase.fill")
                    .foregroundStyle(boxes >= workdays ? AppColor.textSecondary : AppColor.warning)
            }
            .font(AppFont.subheadline)
            .foregroundStyle(AppColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("prep-workdays")
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "shippingbox",
            title: "Plan this week's prep",
            message: "A few boxes of each dish, cooked in one go.",
            action: .init(title: "Suggest a week", icon: "wand.and.stars", perform: suggest),
            secondary: .init(title: "Choose dishes myself", icon: "list.bullet") {
                picker = DishPickerTarget(replacing: nil)
            }
        )
        .transition(.opacity)
    }

    private func dishCards(plan: PrepWeek) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            ForEach(plan.dishes) { dish in
                if let recipe = prep.recipes[dish.recipeID] {
                    PrepDishCard(
                        recipe: recipe,
                        servings: dish.servings,
                        isLocked: plan.preppedAt != nil,
                        setServings: { setServings($0, for: dish.recipeID) },
                        swap: { picker = DishPickerTarget(replacing: dish.recipeID) }
                    )
                    .transition(.scale(scale: 0.95).combined(with: .opacity))
                }
            }
            if plan.dishes.count < prep.dishLimit(schedule: prepSchedule, calendar: calendar) && plan.preppedAt == nil {
                addDishCard
            }
        }
        // Lets the add card stretch to the dish card's height beside it.
        .fixedSize(horizontal: false, vertical: true)
        .scrollReveal()
    }

    private var addDishCard: some View {
        Button {
            picker = DishPickerTarget(replacing: nil)
        } label: {
            VStack(spacing: Spacing.sm) {
                Image(systemName: "plus")
                    .font(AppFont.scaled(20, weight: .semibold))
                    .foregroundStyle(AppColor.accentLight)
                    .accessibilityHidden(true)
                Text("Add a dish")
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
            }
            .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.97))
    }

    private func preppedNote(_ preppedAt: Date) -> some View {
        Label {
            Text("Prepped \(preppedAt.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale))). Enjoy the week.")
        } icon: {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(AppColor.success)
        }
        .font(AppFont.subheadline)
        .foregroundStyle(AppColor.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    // MARK: - Actions

    private func context(now: Date) -> RecipeLibraryEngine.Context {
        let profile = dataStore.profile
        return RecipeLibraryEngine.Context(
            favoriteFoodNames: RecipeLibraryEngine.favoriteFoodNames(
                favoriteIDs: profile.favoriteFoodIDs,
                customFoods: profile.customFoods,
                mealHistory: profile.mealHistory
            ),
            needs: nil,
            now: now,
            calendar: calendar,
            recentMealNames: RecipeLibraryEngine.recentMealNames(in: profile.mealHistory, now: now, calendar: calendar),
            pantry: pantry.keys,
            expiring: FridgeStore.shared.expiringKeys(now: now, calendar: calendar)
        )
    }

    /// "Suggest again" replaces dishes picked and box counts set by hand,
    /// so it can be undone.
    private func suggest() {
        let previous = prep.plan(now: Date(), calendar: calendar).dishes
        AppAnimation.with(AppAnimation.springSmooth) {
            prep.suggestWeek(context: context(now: Date()), schedule: prepSchedule)
        }
        Haptics.impact(.medium)
        if !previous.isEmpty { presentToast("New dishes suggested", undo: .dishes(previous)) }
    }

    /// Plans last week's dishes again. Replacing dishes picked by hand
    /// can be undone, like "Suggest again".
    private func repeatLastWeek() {
        let previous = prep.plan(now: Date(), calendar: calendar).dishes
        AppAnimation.with(AppAnimation.springSmooth) {
            prep.repeatLastWeek(schedule: prepSchedule, calendar: calendar)
        }
        Haptics.impact(.medium)
        if !previous.isEmpty { presentToast("Last week's dishes planned", undo: .dishes(previous)) }
    }

    private func choose(_ recipe: LibraryRecipe, for target: DishPickerTarget) {
        picker = nil
        AppAnimation.with(AppAnimation.springSmooth) {
            prep.replace(target.replacing, with: recipe, schedule: prepSchedule, calendar: calendar)
        }
        Haptics.selection()
    }

    private func setServings(_ servings: Int, for recipeID: String) {
        AppAnimation.with(AppAnimation.springSnappy) {
            prep.setServings(servings, for: recipeID, calendar: calendar)
        }
        Haptics.selection()
    }

    /// How much of the week's shopping is done, read off the one list the
    /// ingredients live on.
    private func prepShopping(plan: PrepWeek) -> some View {
        let origin = ShoppingEntry.Origin.weeklyPrep(weekStart: plan.weekStart)
        let layout = shopping.layout(pantry: pantry.keys)
        let isPrep: (ShoppingListEngine.Row) -> Bool = { $0.origins.contains(origin) }
        let toBuy = layout.toBuy.flatMap(\.rows).filter(isPrep).count
        let ingredients = Set(WeeklyPrepEngine.shoppingList(for: plan.dishes, recipes: prep.recipes).map(\.pantryKey))
        return PrepShoppingLinkCard(toBuy: toBuy, covered: max(0, ingredients.count - toBuy))
    }

    private func toggleTask(_ task: WeeklyPrepEngine.PrepTask) {
        AppAnimation.with(AppAnimation.springSnappy) {
            prep.toggleTask(task.id, calendar: calendar)
        }
        Haptics.impact(.light)
    }

    private func finishPrep() {
        AppAnimation.with(AppAnimation.springSmooth) {
            prep.finishPrep(calendar: calendar)
        }
        Haptics.success()
        presentToast("Boxes in the fridge", undo: .prep)
    }

    /// Logs one serving to today's diary and takes the box out of the fridge.
    /// Deleting that meal, here with Undo or later from the diary, puts
    /// the box back.
    private func eat(_ batch: PrepBoxBatch) {
        guard let recipe = prep.recipes[batch.recipeID] else { return }
        let entry = RecipeLibraryEngine.entry(for: recipe, locale: locale, at: Date(), calendar: calendar)
        dataStore.logMealEntry(entry)
        AppAnimation.with(AppAnimation.springSnappy) { prep.eatOne(batch.id, loggedAs: entry.id, calendar: calendar) }
        Haptics.success()
        presentToast(LocalizedStringResource("Logged to \(entry.category.displayName)"), undo: .meal(entry.id))
    }

    private func presentToast(_ message: LocalizedStringResource, undo: ToastUndo) {
        toastUndo = undo
        toastMessage = message
        toastID += 1
        AppAnimation.with(AppAnimation.toast) { isToastShowing = true }
    }

    private func undo() {
        guard let toastUndo else { return }
        self.toastUndo = nil
        AppAnimation.with(AppAnimation.springSnappy) {
            switch toastUndo {
            case .meal(let mealID): _ = dataStore.unlogMealEntry(id: mealID)
            case .prep: prep.unfinishPrep(calendar: calendar)
            case .dishes(let dishes): prep.setDishes(dishes, calendar: calendar)
            case .batch(let batch): prep.restoreBatch(batch, calendar: calendar)
            case .box(let batch): prep.putBackOne(batch, calendar: calendar)
            case .frozen(let batch): prep.unfreezeOne(batch, calendar: calendar)
            }
        }
        Haptics.impact(.light)
    }

    private func freeze(_ batch: PrepBoxBatch) {
        AppAnimation.with(AppAnimation.springSnappy) { prep.freezeOne(batch.id) }
        Haptics.impact(.light)
        // Its eat-by jumps months and the evening reminder lets go of it,
        // so a mis-tap in the box menu needs a way back.
        presentToast("Box moved to the freezer", undo: .frozen(batch))
    }

    private func discard(_ batch: PrepBoxBatch) {
        AppAnimation.with(AppAnimation.springSnappy) { prep.removeOne(batch.id, calendar: calendar) }
        Haptics.impact(.light)
        presentToast("Box thrown out", undo: .box(batch))
    }

    private func discardAll(_ batch: PrepBoxBatch) {
        AppAnimation.with(AppAnimation.springSnappy) { prep.removeBatch(batch.id, calendar: calendar) }
        Haptics.impact(.light)
        let message: LocalizedStringResource = batch.count == 1 ? "Box thrown out" : "\(batch.count) boxes thrown out"
        presentToast(message, undo: .batch(batch))
    }
}

/// Which dish the picker sheet replaces; nil adds one.
struct DishPickerTarget: Identifiable {
    let replacing: String?
    var id: String { replacing ?? "add" }
}

#Preview {
    NavigationStack {
        WeeklyPrepView()
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
