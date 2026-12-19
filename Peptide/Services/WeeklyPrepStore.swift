import Foundation
import Observation

/// The user's weekly meal prep: a plan per ISO week and the boxes in the
/// fridge and freezer. Device-local Codable state in UserDefaults, like
/// `PantryStore`: what is in this kitchen's fridge is not worth a CloudKit
/// schema change. All the rules live in `WeeklyPrepEngine`.
@MainActor @Observable
final class WeeklyPrepStore {
    static let shared = WeeklyPrepStore()

    private static let storageKey = "weeklyPrep.state"
    /// The last state that wouldn't decode, kept since the next save replaces it.
    static let corruptKey = "weeklyPrep.state.corrupt"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var reminderTask: Task<Void, Never>?

    private(set) var plans: [PrepWeek]
    private(set) var boxes: [PrepBoxBatch]
    /// The box each meal logged by "Eat" came from, by meal id, so
    /// deleting that meal from the diary puts the box back.
    private(set) var eatenBoxes: [UUID: PrepBoxBatch]

    /// The bundled library, and the same by id.
    let library: [LibraryRecipe]
    let recipes: [String: LibraryRecipe]

    private struct State: Codable {
        var plans: [PrepWeek]
        var boxes: [PrepBoxBatch]
        /// Optional so state saved before it existed still decodes.
        var eatenBoxes: [UUID: PrepBoxBatch]?
    }

    /// What still decodes of a state that doesn't, plan by plan and box by box.
    private struct SalvagedState: Decodable {
        var state = State(plans: [], boxes: [], eatenBoxes: nil)

        private enum CodingKeys: String, CodingKey { case plans, boxes, eatenBoxes }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            state.plans = (try? container.decode(LossyArray<PrepWeek>.self, forKey: .plans))?.elements ?? []
            state.boxes = (try? container.decode(LossyArray<PrepBoxBatch>.self, forKey: .boxes))?.elements ?? []
            state.eatenBoxes = try? container.decode([UUID: PrepBoxBatch].self, forKey: .eatenBoxes)
        }
    }

    init(defaults: UserDefaults = .standard, library: [LibraryRecipe] = RecipeLibraryEngine.bundled) {
        self.defaults = defaults
        self.library = library
        recipes = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let state = Self.load(from: defaults)
        plans = state?.plans ?? []
        boxes = state?.boxes ?? []
        eatenBoxes = state?.eatenBoxes ?? [:]
    }

    /// A state that doesn't decode is kept aside, and every plan and box
    /// that still does carries on.
    private static func load(from defaults: UserDefaults) -> State? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        do {
            return try JSONDecoder().decode(State.self, from: data)
        } catch {
            AppLog.persistence.error("Weekly prep unreadable: \(error.localizedDescription, privacy: .public)")
            defaults.set(data, forKey: corruptKey)
            return (try? JSONDecoder().decode(SalvagedState.self, from: data))?.state
        }
    }

    // MARK: - Plan

    func plan(now: Date = .now, calendar: Calendar = .current) -> PrepWeek {
        WeeklyPrepEngine.plan(for: now, in: plans, calendar: calendar)
    }

    /// Meal-prep recipes best first for this week, for the swap sheet.
    func ranked(context: RecipeLibraryEngine.Context) -> [LibraryRecipe] {
        let recent = WeeklyPrepEngine.recentRecipeIDs(in: plans, before: context.now, calendar: context.calendar)
        return WeeklyPrepEngine.ranked(library, context: context, recentRecipeIDs: recent)
    }

    /// Dishes to suggest for the shifts in `schedule` of the week a prep
    /// made now feeds (see `WeeklyPrepEngine.dishesPerWeek`).
    func dishesPerWeek(schedule: WorkSchedule?, now: Date = .now, calendar: Calendar = .current) -> Int {
        WeeklyPrepEngine.dishesPerWeek(
            boxes: WeeklyPrepEngine.boxesNeeded(for: now, schedule: schedule, calendar: calendar),
            portionsPerDish: WeeklyPrepEngine.portionsPerDish(library)
        )
    }

    /// Dishes the week may hold when picked by hand.
    func dishLimit(schedule: WorkSchedule?, now: Date = .now, calendar: Calendar = .current) -> Int {
        WeeklyPrepEngine.dishLimit(suggested: dishesPerWeek(schedule: schedule, now: now, calendar: calendar))
    }

    func suggestWeek(context: RecipeLibraryEngine.Context, schedule: WorkSchedule?) {
        let count = dishesPerWeek(schedule: schedule, now: context.now, calendar: context.calendar)
        let dishes = WeeklyPrepEngine.suggestWeek(from: ranked(context: context), count: count)
        setDishes(dishes, now: context.now, calendar: context.calendar)
    }

    /// Last week's dishes to plan again, as many as this week holds
    /// (`dishLimit`), when there are any to offer (see
    /// `WeeklyPrepEngine.lastWeekDishes`).
    func lastWeekDishes(schedule: WorkSchedule?, now: Date = .now, calendar: Calendar = .current) -> [PrepDish]? {
        WeeklyPrepEngine.lastWeekDishes(
            for: now,
            in: plans,
            recipes: recipes,
            limit: dishLimit(schedule: schedule, now: now, calendar: calendar),
            calendar: calendar
        )
    }

    /// "Same as last week": this week gets last week's dishes and servings.
    func repeatLastWeek(schedule: WorkSchedule?, now: Date = .now, calendar: Calendar = .current) {
        guard let dishes = lastWeekDishes(schedule: schedule, now: now, calendar: calendar) else { return }
        setDishes(dishes, now: now, calendar: calendar)
    }

    /// Replaces the week's dishes, for Undo after "Suggest again" or
    /// "Same as last week".
    func setDishes(_ dishes: [PrepDish], now: Date = .now, calendar: Calendar = .current) {
        update(now: now, calendar: calendar) { $0.dishes = dishes }
    }

    /// Puts `recipe` in place of `recipeID`, or adds it when `recipeID` is
    /// nil and the week has room (`dishLimit`).
    func replace(
        _ recipeID: String?,
        with recipe: LibraryRecipe,
        schedule: WorkSchedule?,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        guard WeeklyPrepEngine.isCandidate(recipe) else { return }
        let limit = dishLimit(schedule: schedule, now: now, calendar: calendar)
        update(now: now, calendar: calendar) { plan in
            guard !plan.recipeIDs.contains(recipe.id) else { return }
            let dish = PrepDish(recipeID: recipe.id, servings: recipe.servings)
            if let recipeID, let index = plan.dishes.firstIndex(where: { $0.recipeID == recipeID }) {
                plan.dishes[index] = dish
            } else if plan.dishes.count < limit {
                plan.dishes.append(dish)
            }
        }
    }

    func setServings(_ servings: Int, for recipeID: String, now: Date = .now, calendar: Calendar = .current) {
        let range = WeeklyPrepEngine.servingRange
        update(now: now, calendar: calendar) { plan in
            guard let index = plan.dishes.firstIndex(where: { $0.recipeID == recipeID }) else { return }
            plan.dishes[index].servings = min(range.upperBound, max(range.lowerBound, servings))
        }
    }

    /// Ticks this week's prep ingredients bought, or back to buy, from
    /// the shopping list.
    func setBought(_ pantryKeys: Set<String>, _ bought: Bool, now: Date = .now, calendar: Calendar = .current) {
        guard !pantryKeys.isEmpty else { return }
        update(now: now, calendar: calendar) { plan in
            if bought {
                plan.bought.formUnion(pantryKeys)
            } else {
                plan.bought.subtract(pantryKeys)
            }
        }
    }

    func toggleTask(_ taskID: String, now: Date = .now, calendar: Calendar = .current) {
        update(now: now, calendar: calendar) { plan in
            if plan.doneTasks.remove(taskID) == nil { plan.doneTasks.insert(taskID) }
        }
    }

    /// Prep day is done: each dish becomes a batch of boxes in the fridge.
    func finishPrep(now: Date = .now, calendar: Calendar = .current) {
        let current = plan(now: now, calendar: calendar)
        guard current.preppedAt == nil, !current.dishes.isEmpty else { return }
        boxes += WeeklyPrepEngine.boxes(for: current.dishes, cookedAt: now)
        update(now: now, calendar: calendar) { $0.preppedAt = now }
        boxesChanged(now: now, calendar: calendar)
    }

    /// Takes "done" back: the boxes it put in leave the list and the plan
    /// opens again, for a tap made before anything was cooked.
    func unfinishPrep(now: Date = .now, calendar: Calendar = .current) {
        let current = plan(now: now, calendar: calendar)
        guard let preppedAt = current.preppedAt else { return }
        let recipeIDs = Set(current.recipeIDs)
        boxes.removeAll { $0.cookedAt == preppedAt && recipeIDs.contains($0.recipeID) }
        update(now: now, calendar: calendar) { $0.preppedAt = nil }
        boxesChanged(now: now, calendar: calendar)
    }

    private func update(now: Date, calendar: Calendar, _ change: (inout PrepWeek) -> Void) {
        var plan = self.plan(now: now, calendar: calendar)
        change(&plan)
        plans.removeAll { $0.weekStart == plan.weekStart }
        plans.append(plan)
        plans = WeeklyPrepEngine.pruned(plans, now: now, calendar: calendar)
        persist()
    }

    // MARK: - Boxes

    /// Boxes to show: fridge first, soonest eat-by first, long-expired ones gone.
    func visibleBoxes(now: Date = .now, calendar: Calendar = .current) -> [PrepBoxBatch] {
        let kept = WeeklyPrepEngine.pruned(boxes, recipes: recipes, now: now, calendar: calendar)
        return WeeklyPrepEngine.sorted(kept, recipes: recipes, calendar: calendar)
    }

    /// Fridge boxes still good on `day`, soonest eat-by first. Visible
    /// boxes include expired ones kept to be thrown out; those are never
    /// offered as a meal.
    func freshBoxes(on day: Date, calendar: Calendar = .current) -> [PrepBoxBatch] {
        visibleBoxes(now: day, calendar: calendar).filter { batch in
            guard !batch.isFrozen else { return false }
            let eatBy = WeeklyPrepEngine.eatBy(batch, fridgeDays: recipes[batch.recipeID]?.fridgeDays, calendar: calendar)
            return WeeklyPrepEngine.freshness(eatBy: eatBy, now: day, calendar: calendar) != .expired
        }
    }

    /// The box to eat on `day` under last night's close (see
    /// `WeeklyPrepEngine.boxToEat`); none when the close chose "No box".
    func boxToEat(on day: Date, plan: EveningClose?, calendar: Calendar = .current) -> PrepBoxBatch? {
        WeeklyPrepEngine.boxToEat(from: freshBoxes(on: day, calendar: calendar), plan: plan)
    }

    /// Logs one serving of the box to eat now, last night's pick while
    /// it's still good, as a meal and takes it out of the fridge, as
    /// eating it in Weekly prep does; deleting the meal puts it back. Nil
    /// when no good box is left or the close chose "No box".
    func eatPlannedBox(
        as category: MealCategory?,
        into dataStore: DataStore,
        locale: Locale,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> MealEntry? {
        guard let batch = boxToEat(on: now, plan: EveningClose.plan(for: now, calendar: calendar), calendar: calendar),
              let recipe = recipes[batch.recipeID]
        else { return nil }
        var entry = RecipeLibraryEngine.entry(for: recipe, locale: locale, at: now, calendar: calendar)
        if let category { entry.category = category }
        dataStore.logMealEntry(entry)
        eatOne(batch.id, loggedAs: entry.id, now: now, calendar: calendar)
        return entry
    }

    /// A recipe cooked outside prep: its leftovers go in the fridge as one
    /// batch cooked now, with the recipe's eat-by. Nil for a recipe not in
    /// the library, whose boxes couldn't be shown or eaten.
    @discardableResult
    func addBoxes(recipeID: String, count: Int, now: Date = .now, calendar: Calendar = .current) -> PrepBoxBatch? {
        guard recipes[recipeID] != nil,
              let batch = WeeklyPrepEngine.boxes(for: [PrepDish(recipeID: recipeID, servings: count)], cookedAt: now).first
        else { return nil }
        boxes.append(batch)
        boxesChanged(now: now, calendar: calendar)
        return batch
    }

    /// Eaten or thrown out: one box fewer.
    func removeOne(_ batchID: UUID, now: Date = .now, calendar: Calendar = .current) {
        boxes = WeeklyPrepEngine.removingOne(from: boxes, id: batchID)
        boxesChanged(now: now, calendar: calendar)
    }

    /// One box thrown out by mistake goes back into its batch.
    func putBackOne(_ batch: PrepBoxBatch, now: Date = .now, calendar: Calendar = .current) {
        boxes = WeeklyPrepEngine.returningOne(batch, to: boxes)
        boxesChanged(now: now, calendar: calendar)
    }

    /// Past its eat-by: the whole batch goes in one tap.
    func removeBatch(_ batchID: UUID, now: Date = .now, calendar: Calendar = .current) {
        boxes.removeAll { $0.id == batchID }
        boxesChanged(now: now, calendar: calendar)
    }

    /// A batch thrown out by mistake comes back as it was.
    func restoreBatch(_ batch: PrepBoxBatch, now: Date = .now, calendar: Calendar = .current) {
        guard !boxes.contains(where: { $0.id == batch.id }) else { return }
        boxes.append(batch)
        boxesChanged(now: now, calendar: calendar)
    }

    /// Eaten and logged as `mealID`: one box fewer, remembered so deleting
    /// the meal can give it back.
    func eatOne(_ batchID: UUID, loggedAs mealID: UUID, now: Date = .now, calendar: Calendar = .current) {
        guard let batch = boxes.first(where: { $0.id == batchID }) else { return }
        eatenBoxes[mealID] = batch
        boxes = WeeklyPrepEngine.removingOne(from: boxes, id: batchID)
        boxesChanged(now: now, calendar: calendar)
    }

    /// The meal eaten from a box was deleted: the box goes back.
    func returnBox(forMeal mealID: UUID, now: Date = .now, calendar: Calendar = .current) {
        guard let batch = eatenBoxes.removeValue(forKey: mealID) else { return }
        boxes = WeeklyPrepEngine.returningOne(batch, to: boxes)
        boxesChanged(now: now, calendar: calendar)
    }

    func freezeOne(_ batchID: UUID, now: Date = .now) {
        boxes = WeeklyPrepEngine.freezingOne(from: boxes, id: batchID, at: now)
        boxesChanged()
    }

    /// A box moved to the freezer by mistake goes back to the fridge.
    func unfreezeOne(_ batch: PrepBoxBatch, now: Date = .now, calendar: Calendar = .current) {
        boxes = WeeklyPrepEngine.unfreezingOne(batch, from: boxes)
        boxesChanged(now: now, calendar: calendar)
    }

    private func boxesChanged(now: Date = .now, calendar: Calendar = .current) {
        boxes = WeeklyPrepEngine.pruned(boxes, recipes: recipes, now: now, calendar: calendar)
        // A box too old to show again needn't be remembered either.
        eatenBoxes = eatenBoxes.filter {
            !WeeklyPrepEngine.pruned([$0.value], recipes: recipes, now: now, calendar: calendar).isEmpty
        }
        persist()
        scheduleReminders()
    }

    /// Rolls the eat-by reminder forward from the boxes there are now.
    /// Called on every change and whenever the app comes forward or
    /// leaves, since the one pending reminder covers only the soonest day.
    func reconcileReminders() async {
        await scheduleReminders().value
    }

    /// One pass at a time, newest wins, as `FridgeStore` does: each waits
    /// for the one before, and a pass replaced before it starts is skipped,
    /// so an eat-then-Undo can't leave the older snapshot's reminder.
    @discardableResult
    private func scheduleReminders() -> Task<Void, Never> {
        let previous = reminderTask
        previous?.cancel()
        let boxes = boxes
        let recipes = recipes
        let task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await PrepBoxReminderScheduler.reconcile(boxes: boxes, recipes: recipes)
        }
        reminderTask = task
        return task
    }

    // MARK: - Storage

    /// A backup's plans and boxes, merged by `DeviceLocalBackup`.
    func restore(plans: [PrepWeek], boxes: [PrepBoxBatch], eatenBoxes: [UUID: PrepBoxBatch]) {
        self.plans = plans
        self.boxes = boxes
        self.eatenBoxes = eatenBoxes
        boxesChanged()
    }

    /// "Delete all data" — the plan and boxes must not survive an erase.
    func deleteAll() {
        plans = []
        boxes = []
        eatenBoxes = [:]
        reminderTask?.cancel()
        defaults.removeObject(forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.corruptKey)
        PrepBoxReminderScheduler.cancel()
    }

    private func persist() {
        do {
            defaults.set(try JSONEncoder().encode(State(plans: plans, boxes: boxes, eatenBoxes: eatenBoxes)), forKey: Self.storageKey)
        } catch {
            AppLog.persistence.error("Weekly prep not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
