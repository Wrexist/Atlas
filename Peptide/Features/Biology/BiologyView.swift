import SwiftUI

/// Root of the Biology tab. Resolves the Biological Age state — locked /
/// building baseline / unlocked — against the user's Pro
/// entitlement + HealthKit history. Hosts the cosmic backdrop,
/// the hero, the upsell card (only when locked), the biomarker
/// list, the edit sheet, and the per-biomarker detail sheet.
struct BiologyView: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @State private var storeService = StoreService.shared

    /// `nil` until the first `refreshState()` lands. Defaulting to
    /// `.locked` flashed the upsell at Pro users on every launch.
    @State private var resolved: BioAgeStateResolver.Resolved?
    @State private var showPaywall = false
    @State private var showEditSheet = false
    @State private var showLabs = false
    @State private var showBioAgeExplainer = false
    @State private var showAskAtlas = false
    /// True when Health is connected but a read type added since (VO2 max,
    /// wrist temperature) has never been put to the user.
    @State private var needsHealthUpgrade = false
    /// Bumped by pull-to-refresh and a fresh Health grant so the
    /// biomarker list re-reads HealthKit without re-keying on config.
    @State private var reloadID = 0
    /// Bumped on return to the foreground and on a new calendar day so the
    /// Biological Age `.task(id:)` re-runs against today's Health data.
    @State private var foregroundRefreshID = 0
    @State private var sleepInsights: SleepInsightsEngine.Insights?
    @State private var nightlyVitals: NightlyVitalsEngine.Summary?
    @State private var daylight: DaylightEngine.Summary?
    @State private var heartFitness: HeartFitnessEngine.Summary?
    @State private var movement: MovementEngine.Summary?
    @State private var trainingLoad: TrainingLoadEngine.Summary?
    @State private var stressTrend: StressTrendEngine.Summary?
    @State private var lateMeal: LateMealSleepEngine.Result?
    @State private var recoveryPatterns: RecoveryDriversEngine.Result?
    @State private var healthMoods: [HealthMood] = []
    /// The latest waist from Health, for Ask Atlas's brief.
    @State private var latestWaist: BodyCurveEngine.Reading?
    /// "Is it working?" for Ask Atlas's brief, read when the chat opens
    /// rather than on every body evaluation.
    @State private var thisWeek: WeeklyBehaviorEngine.Facts?
    /// Drives the per-biomarker detail sheet. Identifiable wrapper
    /// so `.sheet(item:)` lifecycle is clean across taps.
    @State private var detailItem: BiomarkerDetailItem?

    private struct BiomarkerDetailItem: Identifiable {
        let biomarker: Biomarker
        let snapshot: BiomarkerSnapshot
        var id: Biomarker { biomarker }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    BioAgeHeroSection(
                        state: resolved?.state,
                        chronologicalAge: resolved?.chronologicalAge
                            ?? BioAgeStateResolver.chronologicalAgeFallback,
                        noHealthData: dataStore.profile.healthConnected
                            && resolved?.inputs?.healthDataDays == 0,
                        onConnectHealth: heroOffersConnect ? { connectHealth() } : nil,
                        onExplainTapped: { showBioAgeExplainer = true },
                        onAddAge: { appState.showProfile = true }
                    )
                    .sectionAppear(index: 0)

                    if case .locked? = resolved?.state {
                        // No eyebrow: the dial above already says Atlas
                        // Pro, and the card sits lower and level with it.
                        PremiumPromoCard(
                            title: "Your age drivers",
                            subtitle: "See how your habits move the number.",
                            ctaLabel: "Unlock",
                            qualifier: "Available for users 18+",
                            onTap: { presentPaywall() }
                        )
                        .sectionAppear(index: 1)
                    }

                    healthPrompt

                    if let nightlyVitals {
                        NightlyVitalsSection(summary: nightlyVitals, unit: dataStore.profile.bodyMetrics.unit)
                            .transition(.opacity)
                    }

                    if let heartFitness {
                        HeartFitnessSection(summary: heartFitness, sex: dataStore.profile.bodyMetrics.sex)
                            .transition(.opacity)
                    }

                    BiomarkerListSection(
                        visibleBiomarkers: visibleBiomarkers,
                        reloadID: reloadID,
                        onEditTapped: { showEditSheet = true },
                        onSelectBiomarker: { snapshot in
                            openDetail(for: snapshot.biomarker, seed: snapshot)
                        },
                        tileSizes: dataStore.profile.biologyConfig.tileSizes,
                        onResize: resizeTile
                    )

                    if let sleepInsights {
                        SleepInsightsSection(insights: sleepInsights, daylight: daylight, lateMeal: lateMeal)
                        .transition(.opacity)
                    }

                    if let movement {
                        MovementSection(summary: movement)
                            .transition(.opacity)
                    }

                    if let trainingLoad {
                        TrainingLoadSection(summary: trainingLoad)
                            .transition(.opacity)
                    }

                    if let stressTrend {
                        StressTrendSection(summary: stressTrend)
                            .transition(.opacity)
                    }

                    HealthJournalCard(healthMoods: healthMoods, onReflect: openAskAtlas)

                    GlassEntryRow(
                        icon: "cross.vial.fill",
                        title: "Labs",
                        subtitle: labsSubtitle,
                        surface: .card,
                        action: openLabs
                    )
                    .accessibilityHint("Opens your blood-work results")
                    .biologyCardReveal()

                    disclaimerFootnote
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.bottom, Spacing.xl)
                .readableContentWidth()
            }
            .refreshable { await reload() }
            .pageBackground()
            .navigationTitle("Biology")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(.hidden, for: .navigationBar)
            .solidTopScrollEdge()
            .toolbar {
                // In the bar, not floating over the page: a floating pill
                // covered card values ("-1,") wherever the list stopped.
                ToolbarItem(placement: .topBarTrailing) { askAtlasButton }
                ToolbarItem(placement: .topBarTrailing) { ProfileToolbarButton() }
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(source: .performanceAge)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $showEditSheet, onDismiss: persistConfigChanges) {
                EditBiomarkersSheet(
                    config: editConfigBinding,
                    isPro: storeService.isProUser,
                    unit: dataStore.profile.bodyMetrics.unit
                )
                .liquidGlassPresentation()
            }
            .sheet(item: $detailItem) { item in
                BiomarkerDetailSheet(
                    biomarker: item.biomarker,
                    initialSnapshot: item.snapshot,
                    historicalFetcher: { await fetchHistorical(for: item.biomarker) },
                    unit: dataStore.profile.bodyMetrics.unit,
                    onReadingLogged: { reloadID &+= 1 }
                )
                .environment(dataStore)
                .liquidGlassPresentation()
            }
            .sheet(isPresented: $showLabs) {
                LabsView(presentedModally: true)
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $showAskAtlas) {
                AIResearchView(brief: biologyBrief)
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $showBioAgeExplainer) {
                BioAgeExplainerSheet { bioAgeDetail }
                    .environment(dataStore)
                    .liquidGlassPresentation(detents: [.large])
            }
            .onAppear { consumePendingLabsDeepLink() }
            .onChange(of: appState.pendingLabsOpen) { _, _ in
                consumePendingLabsDeepLink()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refreshForCurrentTime() }
            }
            // Neither notification promises main-thread delivery.
            .onReceive(
                NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                    .receive(on: DispatchQueue.main)
            ) { _ in
                refreshForCurrentTime()
            }
            .onReceive(
                NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
                    .receive(on: DispatchQueue.main)
            ) { _ in
                refreshForCurrentTime()
            }
            // Posted on the main actor once Health samples land.
            .onReceive(NotificationCenter.default.publisher(for: .healthSamplesDidChange)) { _ in
                refreshForCurrentTime()
            }
        }
        .appAnimation(AppAnimation.springSmooth, value: healthPromptState)
        // Single `.task(id:)` keyed on the inputs `refreshState` reads.
        // It auto-cancels the prior run when either input changes, so
        // two near-simultaneous changes can't land out of order and
        // leave `resolved` reflecting stale inputs.
        .task(id: RefreshKey(foregroundRefreshID: foregroundRefreshID,
                             isPro: storeService.isProUser,
                             metrics: dataStore.profile.bodyMetrics,
                             weightHistory: dataStore.profile.weightHistory,
                             labHistory: dataStore.profile.labHistory,
                             healthConnected: dataStore.profile.healthConnected)) {
            await refreshState()
        }
        .task(id: SleepKey(reloadID: reloadID, healthConnected: dataStore.profile.healthConnected)) {
            // The screenshot simulator has no Apple Watch nights, so the
            // demo shows a believable fortnight instead of no card.
            let isDemo = ScreenshotMode.shared.isEnabled
            let next = isDemo ? SleepInsightsSection.demoInsights : await SleepInsightsSection.load(
                targetHours: RecoveryScoreEngine.sleepTargetHours(dataStore.profile.workSchedule)
            )
            let vitals = isDemo ? NightlyVitalsSection.demoSummary : await HealthKitService.shared.nightlyVitals()
            let light = isDemo ? SleepInsightsSection.demoDaylight : await SleepInsightsSection.loadDaylight()
            let metrics = dataStore.profile.bodyMetrics
            let heart = isDemo
                ? HeartFitnessSection.demoSummary
                : await HeartFitnessSection.load(age: metrics.age, sex: metrics.sex)
            let moved = isDemo ? MovementSection.demoSummary : await MovementSection.load()
            let load = isDemo ? TrainingLoadSection.demoSummary : await TrainingLoadSection.load()
            let moods = isDemo
                ? HealthJournalCard.demoHealthMoods
                : await HealthKitService.shared.statesOfMind(days: StateOfMindEngine.windowDays)
            let stress = isDemo
                ? StressTrendSection.demoSummary
                : await StressTrendSection.load(
                    workSchedule: dataStore.profile.workSchedule,
                    checkIns: dataStore.profile.outcomeHistory,
                    moods: moods
                )
            let waistStart = BodyCurveEngine.readingsStart(plan: dataStore.profile.program, now: Date(), calendar: .current)
            let waist: BodyCurveEngine.Reading? = isDemo ? nil : await HealthKitService.shared.bodyCurveReadings(.waist, since: waistStart)
                .max { $0.date < $1.date }
            // HealthKit reads don't stop on cancellation; a superseded run
            // must not land after the newer one.
            guard !Task.isCancelled else { return }
            AppAnimation.with(AppAnimation.springSmooth) {
                sleepInsights = next
                nightlyVitals = vitals
                daylight = light
                heartFitness = heart
                movement = moved
                trainingLoad = load
                stressTrend = stress
                healthMoods = moods
                latestWaist = waist
            }
        }
        // Its own task so logging, editing or deleting a meal refreshes the
        // meal-based comparisons without re-reading every other Health summary.
        .task(id: MealKey(reloadID: reloadID, healthConnected: dataStore.profile.healthConnected, meals: mealFingerprint)) {
            let isDemo = ScreenshotMode.shared.isEnabled
            let meals = dataStore.profile.mealHistory
            let result = isDemo ? LateMealSleepRow.demoResult : await LateMealSleepRow.load(meals: meals)
            let patterns = isDemo ? RecoveryPatternsSection.demoResult : await RecoveryPatternsSection.load(meals: meals, workSchedule: dataStore.profile.workSchedule)
            guard !Task.isCancelled else { return }
            AppAnimation.with(AppAnimation.springSmooth) {
                lateMeal = result
                recoveryPatterns = patterns
            }
        }
    }

    private struct MealKey: Equatable {
        let reloadID: Int
        let healthConnected: Bool
        let meals: Int
    }

    /// Changes whenever a meal in either comparison window is logged,
    /// edited or deleted.
    private var mealFingerprint: Int {
        let days = max(LateMealSleepEngine.windowDays, RecoveryDriversEngine.windowNights)
        let since = Date.now.addingTimeInterval(-Double(days + 1) * 86_400)
        var hasher = Hasher()
        for meal in dataStore.profile.mealHistory where meal.date >= since {
            hasher.combine(meal.date)
            hasher.combine(meal.calories)
        }
        return hasher.finalize()
    }

    private struct SleepKey: Equatable {
        let reloadID: Int
        let healthConnected: Bool
    }

    /// Asks for Health access while it's missing, and slides away once
    /// granted rather than vanishing.
    @ViewBuilder
    private var healthPrompt: some View {
        Group {
            if needsHealthConnection && !heroOffersConnect {
                GlassEntryRow(
                    icon: "heart.text.square.fill",
                    title: "Connect Apple Health",
                    subtitle: Text("Fills in cardio fitness, HRV, resting heart rate, sleep and steps"),
                    action: connectHealth
                )
                .accessibilityHint("Asks for read access to Apple Health")
            } else if needsHealthUpgrade {
                GlassEntryRow(
                    icon: "heart.text.square.fill",
                    title: "Allow new Health data",
                    subtitle: Text("Let Winday read your overnight vitals, daylight, workout effort, moods and caffeine"),
                    action: requestNewHealthTypes
                )
                .accessibilityHint("Asks Apple Health for access to your overnight vitals, daylight, workout effort, moods and caffeine")
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
        .sectionAppear(index: 1)
    }

    /// Which Health prompt is showing, so its exit animates.
    private var healthPromptState: Int {
        if needsHealthConnection { return heroOffersConnect ? 3 : 2 }
        return needsHealthUpgrade ? 1 : 0
    }

    /// While the estimate is building, the hero carries the one Connect
    /// button, so the row below it would ask twice.
    private var heroOffersConnect: Bool {
        guard needsHealthConnection, case .building(_, _)? = resolved?.state else { return false }
        return true
    }

    /// The estimate's explanation, at the top of "Why this number": what
    /// moved it, how it has moved, and what it was built from. Only once
    /// there is something to explain — locked and loading show none of it.
    @ViewBuilder
    private var bioAgeDetail: some View {
        if let resolved {
            if case .unlocked(let estimate) = resolved.state {
                BioAgeDriversCard(
                    estimate: estimate,
                    unit: dataStore.profile.bodyMetrics.unit,
                    age: resolved.inputs?.chronologicalAge,
                    sex: resolved.inputs?.sex ?? .unspecified,
                    vo2MaxBetterThan: heartFitness?.cardioFitness?.betterThan
                )
                    .biologyCardReveal()
                BioAgeTrendCard(points: resolved.trend, chronologicalAge: resolved.chronologicalAge)
                    .biologyCardReveal()
            }
            if let inputs = resolved.inputs {
                BioAgeCoverageCard(inputs: inputs, healthConnected: dataStore.profile.healthConnected)
                    .biologyCardReveal()
            }
        }
    }

    /// Pro biomarkers stay in `profile.biologyConfig` after a subscription
    /// lapse so the user's selection survives a re-up — but they're filtered
    /// out of every visible surface while `!isProUser` (audit Biology MED 11).
    /// `EditBiomarkersSheet` already blocks *adding* new Pro entries; this
    /// closes the rendering side of the gate for the list.
    private var visibleBiomarkers: [Biomarker] {
        dataStore.profile.biologyConfig.visibleBiomarkers
            .filter { storeService.isProUser || !$0.requiresPro }
    }

    /// Equatable key for the Biological Age refresh `.task(id:)`: every
    /// profile fact the estimate reads.
    private struct RefreshKey: Equatable {
        let foregroundRefreshID: Int
        let isPro: Bool
        let metrics: BodyMetrics
        let weightHistory: [WeightEntry]
        let labHistory: [LabValue]
        let healthConnected: Bool
    }

    /// Consumes the cross-tab "open Labs" deep-link flag set by the
    /// Home overview card's latest-lab insight tap. Cleared the
    /// moment we present the sheet so re-appearing the tab doesn't
    /// re-fire. Mirrors the consumer that lived on the retired
    /// Insights tab so the deep-link from `HomeView.onTapInsight`
    /// still lands on the right surface after the Insights → Biology
    /// rename.
    private func consumePendingLabsDeepLink() {
        guard appState.pendingLabsOpen else { return }
        appState.pendingLabsOpen = false
        showLabs = true
    }

    // MARK: - Labs & Health

    private var labsSubtitle: Text {
        let count = dataStore.latestLabSummaries.count
        return count == 0
            ? Text("Log blood work and track your results")
            : Text("^[\(count) marker](inflect: true) tracked")
    }

    private func openLabs() {
        Haptics.impact(.light)
        showLabs = true
    }

    private var needsHealthConnection: Bool {
        !dataStore.profile.healthConnected && HealthKitService.shared.isAvailable
    }

    private func connectHealth() {
        Task { @MainActor in
            guard await dataStore.toggleHealthConnection() else { return }
            Haptics.success()
            await reload()
        }
    }

    private func requestNewHealthTypes() {
        Haptics.impact(.light)
        Task { @MainActor in
            guard await HealthKitService.shared.requestAuthorization() else { return }
            Haptics.success()
            await reload()
        }
    }

    /// Foreground return or a new day: HealthKit has new samples (last
    /// night's sleep, this morning's HRV) that the tab would otherwise keep
    /// showing stale until a pull-to-refresh. Both IDs are bumped so the
    /// estimate, biomarker tiles and sleep card all re-read.
    private func refreshForCurrentTime() {
        foregroundRefreshID &+= 1
        reloadID &+= 1
    }

    private func reload() async {
        reloadID &+= 1
        await refreshState()
    }

    // MARK: - Biological Age resolution

    private func refreshState() async {
        let fresh = await dataStore.resolveBiologicalAge(isPro: storeService.isProUser)
        // A superseded run keeps going after cancellation; it must not
        // overwrite the newer run's result when its reads land last.
        guard !Task.isCancelled else { return }
        resolved = fresh
        dataStore.publishBiologicalAge(fresh)
        // Not Pro-gated: the free sleep card reads wrist temperature too.
        if dataStore.profile.healthConnected {
            let unrequested = await HealthKitService.shared.hasUnrequestedReadTypes()
            guard !Task.isCancelled else { return }
            needsHealthUpgrade = unrequested
        } else {
            needsHealthUpgrade = false
        }
    }

    // MARK: - BiologyConfig persistence

    /// Binding into the editable sheet. Reads from
    /// `dataStore.profile.biologyConfig` and writes back through
    /// the same path. The `onDismiss` save batches mutations so
    /// a reorder + show + hide session lands as one persist call.
    private var editConfigBinding: Binding<BiologyConfig> {
        Binding(
            get: { dataStore.profile.biologyConfig },
            set: { dataStore.profile.biologyConfig = $0 }
        )
    }

    private func persistConfigChanges() {
        dataStore.persistProfile()
    }

    private func resizeTile(_ biomarker: Biomarker, to size: BiomarkerTileSize) {
        Haptics.selection()
        AppAnimation.with(AppAnimation.springSnappy) {
            dataStore.profile.biologyConfig.setTileSize(size, for: biomarker)
        }
        dataStore.persistProfile()
    }

    // MARK: - Detail sheet routing

    private func openDetail(for biomarker: Biomarker, seed: BiomarkerSnapshot? = nil) {
        // Lab results have no daily series to chart — their history
        // lives in Labs.
        guard biomarker != .latestLabPanel else {
            openLabs()
            return
        }
        Haptics.impact(.light)
        // Present the sheet immediately with the row's 14-day snapshot
        // (empty when opened from the hero menu), then let it fill in
        // via `historicalFetcher`. Fetching before
        // setting `detailItem` raced on rapid taps: the second tap
        // would overwrite the first `detailItem`, and SwiftUI's
        // `.sheet(item:)` dismisses the first sheet mid-flight on
        // an Identifiable change.
        detailItem = BiomarkerDetailItem(
            biomarker: biomarker,
            snapshot: seed ?? .empty(biomarker)
        )
    }

    /// 90-day fetcher passed to the detail sheet. Same code path
    /// as `openDetail`, just with the long-window day count so
    /// the chart can show seasonal trends.
    private func fetchHistorical(for biomarker: Biomarker) async -> BiomarkerSnapshot? {
        await snapshot(for: biomarker, days: BiomarkerSeriesService.detailWindowDays)
    }

    private func snapshot(for biomarker: Biomarker, days: Int) async -> BiomarkerSnapshot {
        let latestLab = dataStore.latestLabSummaries
            .max(by: { $0.latest.date < $1.latest.date })?
            .latest
        let snapshots = await BiomarkerSeriesService.snapshots(
            for: [biomarker],
            weightHistory: dataStore.profile.weightHistory,
            latestLab: latestLab,
            days: days,
            unit: dataStore.profile.bodyMetrics.unit
        )
        return snapshots.first ?? .empty(biomarker)
    }

    // MARK: - Ask Atlas

    /// Free users see the Pro flag; the tap still opens the paywall.
    private var askAtlasButton: some View {
        Button(action: openAskAtlas) {
            HStack(spacing: Spacing.xs) {
                Label("Ask Winday", systemImage: "sparkles")
                    .labelStyle(.titleAndIcon)
                if !storeService.canAccessAIFeatures {
                    Badge("Pro")
                }
            }
            .font(AppFont.subheadline.weight(.semibold))
            .foregroundStyle(AppColor.accentInkOnWash)
        }
        .accessibilityHint(Text("Opens an AI chat about today's biology"))
    }

    /// Same Pro gate as the research chat it reuses.
    private func openAskAtlas() {
        Haptics.impact(.light)
        if storeService.canAccessAIFeatures {
            // Biology reads no step buckets or nights for the week, so a
            // steps or bedtime plan goes without its count.
            thisWeek = dataStore.weeklyBehavior(weekOf: Date(), steps: nil, sleepStarts: nil)
            showAskAtlas = true
        } else {
            appState.presentedPaywall = .aiResearch
        }
    }

    /// Built when the sheet opens, from the estimate on screen. Before the
    /// first resolve lands there is nothing to explain, so the chat opens
    /// in its plain research mode.
    private var biologyBrief: AIResearchService.Brief? {
        resolved.map {
            AIResearchService.Brief(
                topic: .biology,
                text: BiologyBriefEngine.brief(
                    $0,
                    unit: dataStore.profile.bodyMetrics.unit,
                    journal: HealthJournalStore.shared.entries,
                    outcomes: dataStore.profile.outcomeHistory,
                    healthMoods: healthMoods,
                    readings: .init(
                        vitals: nightlyVitals,
                        sleep: sleepInsights,
                        daylight: daylight,
                        heart: heartFitness,
                        movement: movement,
                        trainingLoad: trainingLoad,
                        stressTrend: stressTrend,
                        stressToday: StressService.shared.latest,
                        lateMeal: lateMeal,
                        recoveryPatterns: recoveryPatterns,
                        today: todayReading,
                        longTerm: longTermReading
                    )
                )
            )
        }
    }

    /// The day the rest of the app plans: training or rest, a lighter
    /// day, the shift, and the food and supplements so far.
    private var todayReading: BiologyBriefEngine.Today {
        let profile = dataStore.profile
        let now = Date()
        let eaten = dataStore.liveConsumption(now: now)
        return BiologyBriefEngine.Today(
            isTrainingDay: NowInputReader.todayChecklist(dataStore: dataStore, now: now).isTrainingDay,
            lighterDay: NowInputReader.lighterDay(dataStore: dataStore, now: now),
            readiness: WorkoutSessionService.shared.readiness,
            shift: profile.workSchedule?.planning(.reminders)?.shift(on: now, calendar: .current),
            caloriesEaten: eaten.caloriesKcal,
            calorieTarget: profile.nutritionTargets?.calories,
            proteinEatenG: eaten.proteinG,
            proteinTargetG: profile.nutritionTargets?.proteinG,
            supplements: profile.supplements.map(\.name),
            pause: TodayChecklistEngine.isPaused(now, profile: profile, calendar: .current) ? profile.routinePause?.reason : nil
        )
    }

    private var longTermReading: BiologyBriefEngine.LongTerm {
        let profile = dataStore.profile
        return BiologyBriefEngine.LongTerm(
            labs: profile.labHistory,
            sex: profile.bodyMetrics.sex,
            waist: latestWaist,
            program: profile.program,
            dietPhase: profile.dietPhase,
            thisWeek: thisWeek,
            topLiftName: thisWeek?.topLift?.exerciseID.flatMap { ExerciseLibrary.shared.lookup(id: $0)?.displayName }
        )
    }

    // MARK: - Paywall

    private func presentPaywall() {
        Haptics.impact(.light)
        showPaywall = true
    }

    private var disclaimerFootnote: some View {
        Text("Winday estimates based on your personal biometrics. Not medical advice.")
            .font(AppFont.scaled(11))
            .foregroundStyle(AppColor.textTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Spacing.lg)
    }
}

#Preview {
    BiologyView()
        .environment(DataStore(seedSampleData: true))
        .environment(AppState())
        .preferredColorScheme(.dark)
}
