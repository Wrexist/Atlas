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

    @State private var showMealScan = false
    @State private var showBarcodeScan = false
    @State private var showTableScan = false
    @State private var openTable: TableRoute?
    @State private var showFoodLibrary = false
    @State private var showTargetsEditor = false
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
    /// Day being viewed, as an offset from today (0 = today). An offset
    /// rather than a Date so the tab still means "today" after midnight.
    /// Owned by the Meals tab so the recipe shelf logs onto the same day.
    @Binding var dayOffset: Int
    /// Most recent water quick-add, kept briefly so it can be undone.
    @State private var lastWaterLog: WaterGlassLog?
    /// Open day picker for copying one meal, or the whole day.
    @State private var copyRequest: CopyRequest?
    /// The one-tap changes made while the diary's toast is up, oldest
    /// first. Undo reverses all of them, so two quick deletes both come
    /// back.
    @State private var pendingDiaryChanges: [DiaryChange] = []
    @State private var showDiaryToast = false
    @State private var diaryToastMessage: LocalizedStringResource = ""
    @State private var diaryToastID = 0

    private struct TableRoute: Identifiable {
        let id: UUID
    }

    /// A diary change the toast's Undo can reverse.
    private enum DiaryChange {
        /// Entries a copy or a Log again added.
        case logged([MealEntry])
        case deleted(DataStore.DeletedMeal)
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
        LifestyleDataLogic.mealDay(offset: dayOffset)
    }

    private var previousDay: Date {
        Calendar.current.date(byAdding: .day, value: -1, to: selectedDay) ?? selectedDay
    }

    /// `.zero` when unset, so the rings show no budget rather than an
    /// invented 2000 kcal one beside "Set your daily targets first".
    private var targets: NutritionTargets {
        dataStore.profile.nutritionTargets ?? .zero
    }

    var body: some View {
        // The Meals tab's one gap between cards: the shelf, fasting and
        // tools under this section already sit `Spacing.lg` apart.
        VStack(spacing: Spacing.lg) {
            MealDaySwitcher(offset: $dayOffset)
                .sectionAppear(index: 0)

            let dayEntries = dataStore.mealEntries(for: selectedDay)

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

            let dailyConsumption = dataStore.consumption(for: selectedDay)
            MacroSummaryRow(
                targets: targets,
                consumed: dailyConsumption,
                unit: dataStore.profile.bodyMetrics.unit,
                waterTargetOz: dataStore.profile.checklistGoalsOrDefault.waterFluidOunces,
                onAddWater: logWater,
                onUndoWater: lastWaterLog == nil ? nil : { undoWater() }
            )
            .contextMenu {
                Button("Edit targets", systemImage: "pencil") {
                    showTargetsEditor = true
                }
            }
            .sectionAppear(index: 1)

            VStack(spacing: Spacing.sm) {
                logFoodMenu
                editTargetsButton
            }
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
                onCopyFromAnotherDay: { category in copyRequest = CopyRequest(category: category) }
            )
            .overlay(alignment: .top) {
                SyncToast(
                    isShowing: $showDiaryToast,
                    message: diaryToastMessage,
                    autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                    action: .init(label: "Undo", perform: undoDiaryChange),
                    presentationID: diaryToastID
                )
                .padding(.top, Spacing.sm)
            }
            .scrollReveal()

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
            if DailyMicronutrientsCard.hasData(dayEntries) {
                DailyMicronutrientsCard(entries: dayEntries)
                    .scrollReveal()
            }
        }
        .onAppear { dataStore.refreshAdaptiveTargets() }
        .sheet(isPresented: $showMealScan) {
            MealScanFlow(onClose: { showMealScan = false }, logDay: selectedDay)
                .environment(dataStore)
        }
        #if DEBUG
        .task {
            if TableScanFixture.isRequested, await TableScanFixture.seedTable(in: dataStore) {
                showTableScan = true
            }
        }
        #endif
        .sheet(isPresented: $showTableScan) {
            TableScanFlow(
                logDay: selectedDay,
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
                logDay: selectedDay
            )
            .environment(dataStore)
        }
        .sheet(isPresented: $showFoodLibrary) {
            FoodLibraryFlow(
                onClose: { showFoodLibrary = false },
                onRequestBarcodeScan: { handleLibraryHandoff(.barcode) },
                onRequestPhotoScan: { handleLibraryHandoff(.photo) },
                initialDeepLink: pendingFoodLogID,
                logDay: selectedDay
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
                expenditure: dataStore.expenditureEstimate(),
                adaptiveEnabled: dataStore.adaptiveTargetsSetting.isEnabled,
                checklistGoals: dataStore.profile.checklistGoalsOrDefault,
                onSave: { targets, adaptive, goals in
                    dataStore.updateNutritionTargets(targets, adaptive: adaptive, checklistGoals: goals)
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
        .task(id: lastWaterLog?.id) {
            // Undo window for the last water quick-add. A newer log
            // restarts the window; switching days drops it below.
            guard lastWaterLog != nil else { return }
            try? await Task.sleep(for: AppAnimation.logSuccessAutoCloseDelay)
            guard !Task.isCancelled else { return }
            AppAnimation.with(AppAnimation.fadeIn) { lastWaterLog = nil }
        }
        .onChange(of: dayOffset) { _, _ in
            lastWaterLog = nil
        }
        .onChange(of: appState.pendingFoodLogID, initial: true) { _, deepLink in
            // Spotlight tapped a food index entry. `initial` covers the
            // tap that also builds the Meals tab for the first time: the
            // link is already set when this view appears, so a plain
            // onChange never fires and the food was dropped.
            guard let deepLink else { return }
            pendingFoodLogID = deepLink
            appState.pendingFoodLogID = nil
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
                case .photo:   showMealScan = true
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
                showMealScan = true
            }
        }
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

    /// Logs water onto the viewed day and opens the Undo window.
    private func logWater(fluidOunces: Double) {
        let date = LifestyleDataLogic.logTimestamp(on: selectedDay)
        dataStore.logWater(fluidOunces: fluidOunces, date: date)
        AppAnimation.with(AppAnimation.fadeIn) {
            lastWaterLog = WaterGlassLog(fluidOunces: fluidOunces, date: date)
        }
    }

    private func undoWater() {
        guard let log = lastWaterLog else { return }
        dataStore.logWater(fluidOunces: -log.fluidOunces, date: log.date)
        Haptics.impact(.light)
        AppAnimation.with(AppAnimation.fadeIn) { lastWaterLog = nil }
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

    private func offerUndo(_ change: DiaryChange, message: LocalizedStringResource) {
        pendingDiaryChanges = (showDiaryToast ? pendingDiaryChanges : []) + [change]
        diaryToastMessage = message
        diaryToastID += 1
        showDiaryToast = true
    }

    private func undoDiaryChange() {
        guard !pendingDiaryChanges.isEmpty else { return }
        for change in pendingDiaryChanges.reversed() {
            switch change {
            case .logged(let meals):
                for meal in meals { dataStore.unlogMealEntry(id: meal.id) }
            case .deleted(let deleted):
                dataStore.restoreMeal(deleted)
            }
        }
        pendingDiaryChanges = []
        Haptics.impact(.light)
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

    /// The tab's one painted action. Every way to log a meal sits behind
    /// it, camera first — the fastest log for a plate — instead of four
    /// equal tiles competing above the diary.
    private var logFoodMenu: some View {
        Menu {
            Button("Scan meal photo", systemImage: "camera.fill") { showMealScan = true }
            Button("Search foods", systemImage: "magnifyingglass") { showFoodLibrary = true }
            Button("Scan barcode", systemImage: "barcode.viewfinder") { showBarcodeScan = true }
            Button("Scan the whole table", systemImage: "square.grid.2x2") { showTableScan = true }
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
        .accessibilityHint(Text("Choose a photo, a search, a barcode or the whole table."))
    }

    /// Targets are edited from here only; the empty-targets prompt
    /// stands in for it until there are targets to edit.
    @ViewBuilder
    private var editTargetsButton: some View {
        if dataStore.profile.nutritionTargets != nil {
            Button { showTargetsEditor = true } label: {
                Label("Edit targets", systemImage: "slider.horizontal.3")
                    .font(AppFont.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .minimumHitArea()
            }
            .buttonStyle(ScalePressStyle())
        }
    }

    private var targetsPrompt: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            IconTile("sparkles", size: 36)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Set your daily targets first")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("Add your height, weight and age in Profile to get calorie and macro targets, or tap Edit targets to set them yourself.")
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
