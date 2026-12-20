import SwiftUI

/// Content of the Meals tab, mounted by `MealsContainerView`.
///
/// Owns every meal-related sheet (food library, barcode, photo,
/// targets editor, meal entry edit) because each one is paired
/// to its own state. SwiftUI bubbles `.sheet(...)` up through the
/// view hierarchy, so attaching them here works identically to
/// attaching them on the container's NavigationStack.
struct HomeMealsSection: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(AppState.self) private var appState
    @Environment(\.locale) private var locale

    @State private var showMealScan = false
    /// The scan sheet opens on the words sheet: "Type or dictate".
    @State private var mealScanStartsWithWords = false
    @State private var showBarcodeScan = false
    @State private var showTableScan = false
    @State private var openTable: TableRoute?
    @State private var showFoodLibrary = false
    @State private var showTargetsEditor = false
    @State private var weekBalance: EnergyBalanceEngine.Balance?
    @State private var editingMealEntry: MealEntry?
    @State private var pendingPhotoFallback = false
    /// Local copy of the Spotlight deep-link so the food library
    /// sheet can read it on first present. Cleared on dismiss so a
    /// re-open without a fresh tap doesn't re-trigger.
    @State private var pendingFoodLogID: FoodLogDeepLink?
    /// Sheet hand-off requested from inside the food library —
    /// `.barcode` or `.photo` so the library can hand the user off
    /// to the right next sheet after dismissing itself.
    @State private var pendingFromLibrary: PendingLibraryHandoff?
    /// The calendar day the Meals screen is drawn for, from the screen,
    /// so a midnight redraws the days without resetting this view's
    /// sheets.
    let today: Date
    /// Day being viewed, as an offset from today (0 = today). An offset
    /// rather than a Date so the tab still means "today" after midnight.
    /// Owned by the Meals tab so the recipe shelf logs onto the same day.
    @Binding var dayOffset: Int
    /// This screen's water quick-adds, so minus takes them back newest
    /// first instead of only the last one.
    @State private var waterUndo = WaterUndoStack()
    /// The past day a log sheet was opened on, kept while it is up so a
    /// return-to-today reset can't move the log onto today. Nil when it
    /// was opened on today, which keeps following today.
    @State private var frozenLogDay: Date?
    /// Open day picker for copying one meal, or the whole day.
    @State private var copyRequest: CopyRequest?
    /// The clock the night-shift carry-over is read on: reset when the
    /// screen appears or its day changes, and when the carry-over ends.
    @State private var now = Date()
    /// The diary's Undo toast. The Meals screen owns and draws it, so it
    /// shows at the top of the visible screen however far the diary is
    /// scrolled.
    let diaryUndo: DiaryUndoToast

    private struct TableRoute: Identifiable {
        let id: UUID
    }

    private struct CopyRequest: Identifiable {
        let id = UUID()
        let category: MealCategory?
    }

    private enum PendingLibraryHandoff {
        case barcode
        case photo
    }

    private var selectedDay: Date {
        LifestyleDataLogic.mealDay(offset: dayOffset, from: today)
    }

    /// The day the open log sheet logs onto.
    private var logDay: Date {
        frozenLogDay ?? selectedDay
    }

    /// Last night's carry-over while today is shown and it still counts.
    private var carryOver: NutritionDayEngine.CarryOver? {
        guard dayOffset == 0, Calendar.current.isDate(today, inSameDayAs: now) else { return nil }
        return dataStore.nutritionCarryOver(now: now)
    }

    private var previousDay: Date {
        Calendar.current.date(byAdding: .day, value: -1, to: selectedDay) ?? selectedDay
    }

    /// `.zero` when unset, so the rings show no budget rather than an
    /// invented 2000 kcal one beside "Set your daily targets first".
    private var targets: NutritionTargets {
        dataStore.profile.nutritionTargets ?? .zero
    }

    /// The selected day's targets: the saved ones plus a group class's share.
    private var dayTargets: NutritionTargets {
        dataStore.nutritionTargets(on: selectedDay) ?? .zero
    }

    var body: some View {
        // The Meals tab's one gap between cards: the shelf, fasting and
        // tools under this section already sit `Spacing.lg` apart.
        VStack(spacing: Spacing.lg) {
            let dayEntries = dataStore.mealEntries(for: selectedDay)
            let isIncomplete = dataStore.isIncompleteDay(selectedDay)

            MealDaySwitcher(
                offset: $dayOffset,
                isIncomplete: dayEntries.isEmpty && !isIncomplete ? nil : isIncomplete,
                onSetIncomplete: { incomplete in
                    AppAnimation.with(AppAnimation.fadeIn) {
                        dataStore.setIncompleteDay(incomplete, on: selectedDay)
                    }
                }
            )
            .sectionAppear(index: 0)

            if dataStore.profile.nutritionTargets == nil {
                targetsPrompt
            }

            if dayOffset == 0, let change = dataStore.unacknowledgedAdaptiveTargetChange {
                AdaptiveTargetNote(
                    change: change,
                    currentCalories: targets.calories,
                    onUndo: {
                        Haptics.impact(.light)
                        AppAnimation.with(AppAnimation.fadeIn) { dataStore.undoAdaptiveTargetChange() }
                    },
                    onDetails: {
                        dataStore.acknowledgeAdaptiveTargetChange()
                        showTargetsEditor = true
                    },
                    onDismiss: {
                        AppAnimation.with(AppAnimation.fadeIn) { dataStore.acknowledgeAdaptiveTargetChange() }
                    }
                )
            }

            // Today runs on until last night's shift is over.
            let carryOver = self.carryOver
            let dailyConsumption = carryOver == nil ? dataStore.consumption(for: selectedDay) : dataStore.liveConsumption(now: now)
            MacroSummaryRow(
                targets: dayTargets,
                consumed: dailyConsumption,
                unit: dataStore.profile.bodyMetrics.unit,
                waterTargetOz: dataStore.profile.checklistGoalsOrDefault.waterFluidOunces,
                onAddWater: logWater,
                onRemoveWater: removeWater
            )
            .sectionAppear(index: 1)
            .task(id: weekBalanceInputs) { refreshWeekBalance() }
            .task(id: carryOver?.end) { await refreshClock(at: carryOver?.end) }

            if let carryOver {
                Label(
                    "Counting calories and macros from yesterday until \(carryOver.end.formatted(date: .omitted, time: .shortened))",
                    systemImage: "moon.zzz"
                )
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("meals-night-shift-day")
            }

            if let boost = dataStore.groupClassBoost(on: selectedDay) {
                Label(
                    "Class day: +\(boost.kcal) kcal and +\(boost.carbsG) g carbs on your targets",
                    systemImage: "figure.strengthtraining.traditional"
                )
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("meals-class-day")
            }

            if dayOffset == 0, let balance = weekBalance {
                EnergyBalanceRow(balance: balance) { showTargetsEditor = true }
                    .transition(.opacity)
            }

            if isIncomplete {
                Label("Not complete, doesn't count toward expenditure", systemImage: "circle.dashed")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
                    .accessibilityIdentifier("meals-day-incomplete")
            }

            // One row: the page's single call to action, with the rarely
            // used targets editor as a quiet square beside it rather than
            // a floating link of its own.
            HStack(spacing: Spacing.sm) {
                logFoodMenu
                editTargetsButton
            }
            .fixedSize(horizontal: false, vertical: true)
            .sectionAppear(index: 2)

            if let table = latestTable(in: dayEntries) {
                LatestTableCard(moment: table.moment, dishes: table.dishes) {
                    openTable = TableRoute(id: table.moment.id)
                }
                .scrollReveal()
            }

            // Always shown: its empty state is the "nothing logged" answer
            // when the user steps back to an empty day.
            TodaysMealsCard(
                entries: dayEntries,
                dayTitle: dayOffset == 0 ? nil : MealDaySwitcher.title(for: selectedDay),
                onEdit: { entry in editingMealEntry = entry },
                onLogAgain: logAgain,
                onDelete: deleteMeal,
                previousDayCategories: Set(dataStore.mealEntries(for: previousDay).map(\.category)),
                previousDayName: MealDaySwitcher.inlineTitle(for: previousDay),
                onCopyFromPreviousDay: { category in copyMeals(from: previousDay, category: category) },
                onCopyFromAnotherDay: { category in copyRequest = CopyRequest(category: category) },
                usual: usualMeals(lacking: Set(dayEntries.map(\.category))),
                onLogUsual: logUsual,
                carriedOver: carryOver.map { dataStore.mealEntries(for: $0.day) } ?? []
            )
            .scrollReveal()

            // A zero fiber target turns the weekly line off.
            if dayOffset == 0, !dayEntries.isEmpty, let fiberTarget = dataStore.profile.nutritionTargets?.fiberG, fiberTarget > 0 {
                WeeklyFiberLine(targetG: fiberTarget)
            }

            MealStreakBadge(
                currentStreak: dataStore.mealLoggingStreak,
                bestStreak: dataStore.bestMealLoggingStreak
            )
            .scrollReveal()

            // Only once a logged food carries label data: a card of
            // "Unavailable" rows answers nothing.
            if DailyMealNutrientsCard.hasData(dayEntries) {
                DailyMealNutrientsCard(entries: dayEntries, fiberTargetG: dataStore.profile.nutritionTargets?.fiberG)
                    .scrollReveal()
            }
            if DailyFatBalanceCard.hasData(dayEntries) {
                DailyFatBalanceCard(entries: dayEntries)
                    .scrollReveal()
            }
            if DailyNutritionAnalysisCard.hasData(dayEntries) {
                DailyNutritionAnalysisCard(entries: dayEntries, weightKg: dataStore.currentBodyMetrics.weightKg)
                    .scrollReveal()
            }
            if DailyMicronutrientsCard.hasData(dayEntries) {
                DailyMicronutrientsCard(entries: dayEntries)
                    .scrollReveal()
            }
        }
        .onAppear {
            now = Date()
            dataStore.refreshAdaptiveTargets()
        }
        .onChange(of: today) { now = Date() }
        .sheet(isPresented: $showMealScan) {
            MealScanFlow(
                startsWithWords: mealScanStartsWithWords,
                onClose: { showMealScan = false },
                logDay: logDay
            )
                .environment(dataStore)
        }
        #if DEBUG
        .task {
            if TableScanFixture.isRequested, await TableScanFixture.seedTable(in: dataStore) {
                freezeLogDay()
                showTableScan = true
            }
            if let entry = MealEditorFixture.entryIfRequested(swedish: LibraryRecipe.isSwedish(locale)) {
                editingMealEntry = entry
            }
            await FoodPicturesFixture.seedIfRequested(in: dataStore, swedish: LibraryRecipe.isSwedish(locale))
        }
        #endif
        .sheet(isPresented: $showTableScan) {
            TableScanFlow(
                logDay: logDay,
                onKeep: keepTable,
                onClose: { showTableScan = false }
            )
            .environment(dataStore)
        }
        .fullScreenCover(item: $openTable) { route in
            PlateTableView(momentID: route.id, onClose: { openTable = nil })
                .environment(dataStore)
        }
        .sheet(isPresented: $showBarcodeScan) {
            BarcodeScanFlow(
                onClose: { showBarcodeScan = false },
                onRequestPhotoFallback: handlePhotoFallback,
                logDay: logDay
            )
            .environment(dataStore)
        }
        .sheet(isPresented: $showFoodLibrary) {
            FoodLibraryFlow(
                onClose: { showFoodLibrary = false },
                onRequestBarcodeScan: { handleLibraryHandoff(.barcode) },
                onRequestPhotoScan: { handleLibraryHandoff(.photo) },
                initialDeepLink: pendingFoodLogID,
                logDay: logDay
            )
            .environment(dataStore)
            .liquidGlassPresentation()
            .onDisappear {
                // Single-use deep link — once the library sheet has
                // either consumed it or been dismissed, clear so a
                // re-open without a fresh tap starts cleanly.
                pendingFoodLogID = nil
            }
        }
        .sheet(isPresented: $showTargetsEditor) {
            NutritionTargetsEditor(
                initial: dataStore.profile.nutritionTargets ?? .zero,
                bodyMetrics: dataStore.currentBodyMetrics,
                goalRaw: dataStore.profile.primaryGoal,
                savedPhase: dataStore.profile.dietPhase,
                expenditure: dataStore.expenditureEstimate(),
                adaptive: dataStore.adaptiveTargetsSetting,
                checklistGoals: dataStore.profile.checklistGoalsOrDefault,
                onSave: { targets, adaptive, goals, phase in
                    dataStore.updateNutritionTargets(targets, adaptive: adaptive, checklistGoals: goals, dietPhase: phase)
                    showTargetsEditor = false
                },
                onCancel: { showTargetsEditor = false }
            )
            .liquidGlassPresentation()
        }
        .sheet(item: $editingMealEntry) { entry in
            MealEntryEditorSheet(
                initial: entry,
                onSave: { updated in
                    dataStore.updateMealEntry(updated)
                    editingMealEntry = nil
                },
                onDelete: { id in
                    editingMealEntry = nil
                    deleteMeal(id)
                },
                onCancel: { editingMealEntry = nil }
            )
            .liquidGlassPresentation()
        }
        .sheet(item: $copyRequest) { request in
            MealCopySourceSheet(
                targetDay: selectedDay,
                category: request.category,
                onCopy: { sourceDay in
                    copyRequest = nil
                    copyMeals(from: sourceDay, category: request.category)
                },
                onCancel: { copyRequest = nil }
            )
            .environment(dataStore)
            .liquidGlassPresentation()
        }
        .closesSheetsForRouting(isPresenting: isPresentingSheet, close: closeSheets)
        .onChange(of: appState.pendingFoodLogID, initial: true) { _, deepLink in
            // Spotlight tapped a food index entry. `initial` covers the
            // tap that also builds the Meals tab for the first time: the
            // link is already set when this view appears, so a plain
            // onChange never fires and the food was dropped.
            guard let deepLink else { return }
            pendingFoodLogID = deepLink
            appState.pendingFoodLogID = nil
            freezeLogDay()
            showFoodLibrary = true
        }
        .onChange(of: showFoodLibrary) { _, isPresented in
            // Sheet handoff: when the library dismisses with a
            // pending follow-up, open the requested sheet after
            // the dismiss animation settles. SwiftUI won't show
            // two sheets at the same time, so chaining on real
            // state is more robust than guessing the duration.
            guard !isPresented, let handoff = pendingFromLibrary else { return }
            pendingFromLibrary = nil
            Task { @MainActor in
                try? await Task.sleep(for: AppAnimation.sheetDismissDelay)
                switch handoff {
                case .barcode: showBarcodeScan = true
                case .photo:   openMealScan(words: false)
                }
            }
        }
        .onChange(of: showBarcodeScan) { _, isPresented in
            // Sheet handoff: when the barcode sheet dismisses with
            // a pending fallback, present the photo sheet. Same
            // pattern as the library handoff above.
            guard !isPresented, pendingPhotoFallback else { return }
            pendingPhotoFallback = false
            Task { @MainActor in
                try? await Task.sleep(for: AppAnimation.sheetDismissDelay)
                openMealScan(words: false)
            }
        }
    }

    private var isPresentingSheet: Bool {
        showMealScan || showBarcodeScan || showTableScan || openTable != nil
            || showFoodLibrary || showTargetsEditor || editingMealEntry != nil || copyRequest != nil
    }

    /// Drops the pending hand-offs first, so closing the library or the
    /// barcode scanner doesn't chain into the next scanner.
    private func closeSheets() {
        pendingFromLibrary = nil
        pendingPhotoFallback = false
        showMealScan = false
        showBarcodeScan = false
        showTableScan = false
        openTable = nil
        showFoodLibrary = false
        showTargetsEditor = false
        editingMealEntry = nil
        copyRequest = nil
    }

    /// The newest table on the viewed day that still has a dish in the
    /// diary.
    private func latestTable(in entries: [MealEntry]) -> (moment: TableMoment, dishes: [TableDish])? {
        for moment in TableMomentStore.shared.moments(on: selectedDay).reversed() {
            let dishes = moment.logged(in: entries)
            if !dishes.isEmpty { return (moment, dishes) }
        }
        return nil
    }

    /// Closes the scan sheet and writes the table behind it, so the
    /// "Adding 2 of 4 dishes…" pill plays on the Meals screen.
    private func keepTable(_ draft: TableMomentStore.Draft) {
        showTableScan = false
        Task { await TableMomentStore.shared.keep(draft, in: dataStore) }
    }

    /// Logs water onto the viewed day and remembers it for minus.
    private func logWater(fluidOunces: Double) {
        let date = LifestyleDataLogic.logTimestamp(on: selectedDay)
        dataStore.logWater(fluidOunces: fluidOunces, date: date)
        waterUndo.push(WaterGlassLog(fluidOunces: fluidOunces, date: date))
    }

    /// Takes back the viewed day's newest quick-add, or one glass when
    /// none is left to take back (water logged earlier or elsewhere).
    private func removeWater() {
        guard let removal = waterUndo.nextRemoval(
            on: selectedDay,
            dayTotal: dataStore.consumption(for: selectedDay).waterFluidOunces,
            glass: TodayChecklistEngine.glassFluidOunces(for: dataStore.profile.bodyMetrics.unit),
            fallbackDate: LifestyleDataLogic.logTimestamp(on: selectedDay)
        ) else { return }
        dataStore.logWater(fluidOunces: -removal.fluidOunces, date: removal.date)
    }

    /// Duplicates a logged meal onto the viewed day at the current
    /// clock time.
    private func logAgain(_ entry: MealEntry) {
        let date = LifestyleDataLogic.logTimestamp(on: selectedDay)
        let copy = LifestyleDataLogic.relogged(entry, at: date)
        dataStore.logMealEntry(copy)
        Haptics.success()
        offerUndo(.logged([copy]), message: LocalizedStringResource(
            "Logged \(entry.name) again",
            comment: "Toast after Log again in the meal diary. The value is the meal's name."
        ))
    }

    /// Deletes straight away and offers Undo, rather than asking first.
    private func deleteMeal(_ id: UUID) {
        guard let deleted = dataStore.unlogMealEntry(id: id) else { return }
        Haptics.impact(.medium)
        offerUndo(.deleted(deleted), message: LocalizedStringResource(
            "Deleted \(deleted.entry.name)",
            comment: "Toast after deleting a meal from the diary. The value is the meal's name."
        ))
    }

    /// The usual meal of each slot the viewed day lacks, on days up to
    /// today: a future day can't be logged.
    private func usualMeals(lacking logged: Set<MealCategory>) -> [MealCategory: TodaysMealsCard.Usual] {
        guard dayOffset <= 0 else { return [:] }
        var result: [MealCategory: TodaysMealsCard.Usual] = [:]
        for category in MealCategory.allCases where !logged.contains(category) {
            guard let source = dataStore.mealSourceDay(category, for: selectedDay), source.isUsual else { continue }
            let meals = DailyReminderEngine.meals(category, on: source.day, in: dataStore.profile.mealHistory)
            guard !meals.isEmpty else { continue }
            result[category] = TodaysMealsCard.Usual(
                names: meals.map(\.name).joined(separator: ", "),
                calories: meals.reduce(0) { $0 + $1.calories }
            )
        }
        return result
    }

    private func logUsual(_ category: MealCategory) {
        guard let source = dataStore.mealSourceDay(category, for: selectedDay), source.isUsual else { return }
        let copies = dataStore.copyMeals(from: source.day, to: selectedDay, category: category)
        guard !copies.isEmpty else { return }
        Haptics.success()
        offerUndo(.logged(copies), message: LocalizedStringResource(
            "\(category.displayName) logged",
            comment: "Notification title after 'Log my usual' copied a meal. The value is the meal slot, e.g. Lunch."
        ))
    }

    /// Copies one meal (or the whole day when `category` is nil) from
    /// `sourceDay` onto the viewed day and opens the Undo toast.
    private func copyMeals(from sourceDay: Date, category: MealCategory?) {
        let copies = dataStore.copyMeals(from: sourceDay, to: selectedDay, category: category)
        guard !copies.isEmpty else { return }
        Haptics.success()
        offerUndo(.logged(copies), message: LocalizedStringResource(
            "Copied from \(MealDaySwitcher.inlineTitle(for: sourceDay))",
            comment: "Toast after copying meals in the diary. The value is the source day, e.g. “yesterday”."
        ))
    }

    private func offerUndo(_ change: DiaryUndoToast.Change, message: LocalizedStringResource) {
        diaryUndo.offer(change, message: message)
    }

    /// Sets a flag and dismisses the barcode sheet — the .onChange
    /// on `showBarcodeScan` above presents the photo sheet once the
    /// dismiss has actually completed.
    private func handlePhotoFallback() {
        pendingPhotoFallback = true
        showBarcodeScan = false
    }

    /// Records the library's requested follow-up and starts the
    /// dismiss; `.onChange(of: showFoodLibrary)` opens the second
    /// sheet once the first has actually gone away.
    private func handleLibraryHandoff(_ next: PendingLibraryHandoff) {
        pendingFromLibrary = next
        showFoodLibrary = false
    }

    /// Moves the clock on once the carry-over ends, so the rings drop
    /// back to today's own figures without waiting for another redraw.
    private func refreshClock(at end: Date?) async {
        guard let end else { return }
        try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
        guard !Task.isCancelled else { return }
        now = Date()
    }

    /// What the week's balance reads, so it is recomputed only when one
    /// of them changes rather than on every render.
    private var weekBalanceInputs: String {
        let profile = dataStore.profile
        return [
            DayKey.compact(Date(), calendar: .current),
            "\(profile.dailyConsumption.count)",
            "\(profile.dailyConsumption.values.reduce(0) { $0 + $1.caloriesKcal })",
            "\(profile.weightHistory.count)",
            "\(profile.weightHistory.last?.kg ?? 0)",
            "\(profile.dietPhase.map { "\($0)" } ?? "-")",
            "\(UncountedDaysEngine.intakeDayKeys(of: profile).count)",
        ].joined(separator: "|")
    }

    /// The last seven complete days against the expenditure estimate. The
    /// plan is the offset after the safety floor, as the target is, so
    /// eating a floored target reads as on plan.
    private func refreshWeekBalance() {
        let profile = dataStore.profile
        let metrics = dataStore.currentBodyMetrics
        let expenditure = dataStore.expenditureEstimate()
        let balance = EnergyBalanceEngine.week(
            intake: Array(profile.dailyConsumption.values),
            expenditure: expenditure,
            plannedOffset: profile.dietPhase.flatMap { phase in
                expenditure.flatMap { NutritionMath.plannedCalorieOffset(for: metrics, maintenanceKcal: Double($0.kcal), phase: phase) }
            },
            uncountedDays: UncountedDaysEngine.intakeDayKeys(of: profile),
            now: Date(),
            calendar: .current
        )
        AppAnimation.with(AppAnimation.fadeIn) { weekBalance = balance }
    }

    /// The tab's one painted action. Every way to log a meal sits behind
    /// it, camera first — the fastest log for a plate — instead of four
    /// equal tiles competing above the diary.
    private var logFoodMenu: some View {
        Menu {
            Button("Scan meal photo", systemImage: "camera.fill") { freezeLogDay(); openMealScan(words: false) }
            Button("Type or dictate", systemImage: "mic.fill") { freezeLogDay(); openMealScan(words: true) }
            Button("Search foods", systemImage: "magnifyingglass") { freezeLogDay(); showFoodLibrary = true }
            Button("Scan barcode", systemImage: "barcode.viewfinder") { freezeLogDay(); showBarcodeScan = true }
            Button("Scan the whole table", systemImage: "square.grid.2x2") { freezeLogDay(); showTableScan = true }
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "plus")
                    .font(AppFont.scaled(16, weight: .bold))
                    .accessibilityHidden(true)
                Text("Log food")
                    .font(AppFont.scaled(16, weight: .bold))
            }
            .primaryCTAChrome(shape: .rounded)
        }
        .accessibilityHint(Text("Choose a photo, your own words, a search, a barcode or the whole table."))
    }

    /// Called when a log sheet opens from the menu, not on a hand-off
    /// between sheets, which keeps the day the first sheet opened on.
    private func freezeLogDay() {
        frozenLogDay = dayOffset < 0 ? selectedDay : nil
    }

    private func openMealScan(words: Bool) {
        mealScanStartsWithWords = words
        showMealScan = true
    }

    /// Targets are edited from here only; the empty-targets prompt
    /// stands in for it until there are targets to edit. As tall as Log
    /// food and square, so the two read as one control row.
    @ViewBuilder
    private var editTargetsButton: some View {
        if dataStore.profile.nutritionTargets != nil {
            Button { showTargetsEditor = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .frame(minWidth: Spacing.minimumHitTarget + Spacing.sm, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .glassControl(.rect(cornerRadius: Spacing.cardCornerRadius))
            }
            .buttonStyle(ScalePressStyle())
            .accessibilityLabel(Text("Edit targets"))
        }
    }

    private var targetsPrompt: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            IconTile("sparkles", size: 36)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Set your daily targets first")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("Tap Edit targets and Winday suggests calories and macros from your height, weight and age. You can change them any time.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Edit targets") { showTargetsEditor = true }
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.accentInkOnWash)
                    .minimumHitArea()
                    .padding(.top, Spacing.xs)
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassControl(
            .rect(cornerRadius: Spacing.cardCornerRadius),
            tint: AppColor.accentPrimary.opacity(0.10),
            border: AppColor.accentPrimary.opacity(0.35)
        )
    }
}

/// The Meals diary's Undo toast: the one-tap changes of one kind made while
/// it is up, oldest first, and what it says. Undo reverses all of them, so
/// two quick deletes both come back, but a copy made after a delete undoes
/// only the copy the toast names.
@MainActor @Observable
final class DiaryUndoToast {
    /// A diary change the toast's Undo can reverse.
    enum Change {
        /// Entries a copy or a Log again added.
        case logged([MealEntry])
        case deleted(DataStore.DeletedMeal)

        var isDeletion: Bool {
            switch self {
            case .logged: return false
            case .deleted: return true
            }
        }
    }

    var isShowing = false
    private(set) var message: LocalizedStringResource = ""
    private(set) var presentationID = 0
    private var pending: [Change] = []

    func offer(_ change: Change, message: LocalizedStringResource) {
        let batches = isShowing && pending.last?.isDeletion == change.isDeletion
        pending = (batches ? pending : []) + [change]
        self.message = message
        presentationID += 1
        isShowing = true
    }

    func undo(in dataStore: DataStore) {
        guard !pending.isEmpty else { return }
        for change in pending.reversed() {
            switch change {
            case .logged(let meals):
                for meal in meals { dataStore.unlogMealEntry(id: meal.id) }
            case .deleted(let deleted):
                dataStore.restoreMeal(deleted)
            }
        }
        pending = []
        Haptics.impact(.light)
    }
}
