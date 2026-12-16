import SwiftUI

/// Bevel-style three-ring hero at the top of Today.
/// Training days this week / Recovery (HRV + sleep + RHR composite)
/// / Sleep (last night's hours vs target). Each ring tells a
/// distinct part of "should I push or recover today?" so the user
/// gets the same one-glance answer Bevel / Whoop give for training.
/// Protocols are an optional extra, so dose adherence has no ring here;
/// it lives in Today's doses section.
///
/// The trio drives off `HeroMetricSnapshot` which is built once on
/// view appear and refreshed when scene phase returns to .active.
/// Async HealthKit reads happen inside the snapshot builder; the
/// view never blocks waiting for them — a ring without data is left
/// out rather than drawn empty, and what's missing is named once in a
/// one-line footer. With no ring to show, that line is the whole card.
struct HeroMetricTrio: View {
    let snapshot: HeroMetricSnapshot
    var onTapRing: ((HeroMetricKind) -> Void)?
    /// Tap handler for the "Connect Apple Health" footer. The footer
    /// used to be display-only — it named the fix (connect Health)
    /// and offered no way to do it (audit Accessibility/empty-state
    /// finding). Nil keeps the footer as a plain label.
    var onConnectHealth: (() -> Void)?
    /// Distinct trained days this week and the weekly target, for the
    /// first ring.
    let workoutsDone: Int
    let workoutsTarget: Int
    var onTapWorkouts: (() -> Void)?
    /// True until the first HealthKit snapshot lands. The rings render
    /// as a shimmering placeholder instead of flashing "—" first.
    var isLoading = false

    /// Width of the ring row, measured so the rings shrink to fit on
    /// small phones instead of clipping. Zero until first layout.
    @State private var rowWidth: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let maxRingDiameter: CGFloat = 96
    private static let strokeRatio: CGFloat = 9 / 96

    private var ringDiameter: CGFloat {
        guard rowWidth > 0 else { return Self.maxRingDiameter }
        return min(Self.maxRingDiameter, (rowWidth - 2 * Self.tileSpacing) / 3)
    }

    private var ringStrokeWidth: CGFloat {
        ringDiameter * Self.strokeRatio
    }

    var body: some View {
        VStack(spacing: Spacing.sm) {
            ringRowContainer

            if !isLoading, let stress = snapshot.stressDay, let text = Self.stressText(stress) {
                stressLine(stress, text: text)
            }

            if !isLoading {
                if snapshot.needsHealthConnection {
                    healthConnectionFooter
                } else if snapshot.awaitsHealthData {
                    footerContent(Self.awaitingDataMessage, chevron: false)
                        .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(Spacing.cardPadding)
        .glanceSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today's metrics")
        .accessibilityIdentifier("hero-trio")
    }

    /// The Health rings that have data. While loading every ring shows,
    /// as a placeholder, so the card doesn't jump once values land.
    private var shownRings: [HeroMetricKind] {
        isLoading ? HeroMetricKind.allCases : HeroMetricKind.allCases.filter { snapshot.value(for: $0).isAvailable }
    }

    private var ringRowContainer: some View {
        Group {
            if isLoading {
                ringRow
                    .redacted(reason: .placeholder)
                    .shimmer()
                    .allowsHitTesting(false)
                    .accessibilityLabel("Loading today's metrics")
            } else {
                ringRow
            }
        }
        // minWidth 0 makes the frame report the proposed width even
        // while the rings are still at full size, so the measurement
        // below is the space available rather than the rings' width.
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
    }

    /// Wide enough that the three pills read as three tiles, not one bar.
    private static let tileSpacing = Spacing.md

    private var ringRow: some View {
        HStack(alignment: .top, spacing: Self.tileSpacing) {
            workoutsTile(done: workoutsDone, target: workoutsTarget)
            ForEach(Array(shownRings.enumerated()), id: \.element) { offset, kind in
                ringTile(kind, value: snapshot.value(for: kind), order: offset + 1)
            }
        }
    }

    // MARK: - Ring tile

    /// Rings fill left to right, one beat apart, and each number counts up
    /// on the same beat so it lands with its arc.
    private static func appearDelay(order: Int) -> Double {
        Double(order) * AppAnimation.sectionDelay * 2
    }

    private func ringTile(_ kind: HeroMetricKind, value: HeroMetricValue, order: Int) -> some View {
        let delay = Self.appearDelay(order: order)
        return Button {
            onTapRing?(kind)
        } label: {
            tile(
                progress: value.progress,
                gradient: kind.gradient(active: value.isAvailable),
                tint: value.isAvailable ? kind.tint : nil,
                icon: kind.icon,
                label: kind.label,
                delay: delay,
                // Recovery + Sleep crossing 100 is no finished task
                // (great recovery is the ceiling), so they never
                // celebrate; the workouts ring does.
                celebrates: false
            ) {
                if value.isAvailable {
                    CountUpNumber(value: value.displayPercent, delay: delay) { Text("\($0)%") }
                } else {
                    Text("—")
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.96))
        .accessibilityLabel(value.accessibilityLabel(for: kind))
        .accessibilityIdentifier(kind == .recovery ? "hero-ring-recovery" : "hero-ring-sleep")
    }

    private func workoutsTile(done: Int, target: Int) -> some View {
        let progress = target > 0 ? min(1, Double(done) / Double(target)) : 0
        return Button {
            onTapWorkouts?()
        } label: {
            tile(
                progress: progress,
                gradient: [AppColor.accentLight, AppColor.accentPrimary],
                // No training yet this week reads as not started, not as
                // a coloured zero.
                tint: done > 0 ? AppColor.accentPrimary : nil,
                icon: "dumbbell.fill",
                label: "Training days",
                delay: 0,
                celebrates: true
            ) {
                CountUpNumber(value: done) { Text("\($0)/\(target)") }
            }
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.96))
        .accessibilityLabel("Training days this week, \(done) of \(target)")
        .accessibilityHint("Opens Train")
    }

    /// One column in the shared glance tile, sized to the row.
    private func tile<Number: View>(
        progress: Double,
        gradient: [Color],
        tint: Color?,
        icon: String,
        label: LocalizedStringKey,
        delay: Double,
        celebrates: Bool,
        @ViewBuilder number: @escaping () -> Number
    ) -> some View {
        GlanceRingTile(
            progress: progress,
            diameter: ringDiameter,
            strokeWidth: ringStrokeWidth,
            gradient: gradient,
            tint: tint,
            icon: icon,
            label: label,
            delay: delay,
            celebrates: celebrates,
            number: number
        )
    }

    // MARK: - Stress

    /// One line under the rings, only when stress is worth a look: Raised
    /// or High now, or a real stretch of High earlier today. A calm day
    /// shows nothing, so the line never turns into daily noise. It opens
    /// the Energy sheet, where stress sits under the curve it drains.
    /// Accent only at High.
    private func stressLine(_ stress: StressEngine.Day, text: Text) -> some View {
        let isHigh = stress.current?.zone == .high
        let size = min(dynamicTypeSize, .accessibility2)
        return Button {
            onTapRing?(.recovery)
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "waveform.path.ecg")
                    .font(AppFont.scaled(11, weight: .semibold, in: size))
                    .foregroundStyle(isHigh ? AppColor.accentPrimary : AppColor.textSecondary)
                    .accessibilityHidden(true)
                text
                    .font(AppFont.scaled(11, weight: .semibold, in: size))
                    .foregroundStyle(isHigh ? AppColor.textPrimary : AppColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold, in: size))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.96))
        .minimumHitArea()
        // The hit area stays 44 pt; the text sits close under the rings.
        .padding(.vertical, -Spacing.sm)
        .accessibilityLabel(text)
        .accessibilityHint("Opens Energy")
        .accessibilityIdentifier("hero-stress")
    }

    /// Minutes of High that earn the line on an otherwise calm moment.
    static let highMinutesWorthShowing = 15

    static func stressText(_ stress: StressEngine.Day) -> Text? {
        guard stress.hasData else { return nil }
        if let current = stress.current, current.zone == .raised || current.zone == .high {
            return Text("Stress: \(StressDaySection.name(current.zone))")
        }
        let high = stress.minutes[.high] ?? 0
        if high >= highMinutesWorthShowing {
            return Text("Stress: \(high) min High today")
        }
        return nil
    }

    // MARK: - Footer

    @ViewBuilder
    private var healthConnectionFooter: some View {
        if let onConnectHealth {
            Button(action: onConnectHealth) {
                footerContent(Self.connectHealthMessage, chevron: true)
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.96))
            .minimumHitArea()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Connect Apple Health for Recovery and Sleep scores")
            .accessibilityHint("Asks for Apple Health access")
        } else {
            footerContent(Self.connectHealthMessage, chevron: false)
        }
    }

    private static var connectHealthMessage: LocalizedStringKey {
        "Connect Apple Health for Recovery and Sleep scores"
    }
    private static var awaitingDataMessage: LocalizedStringKey {
        "Not enough recent Health data — wear your Apple Watch overnight to build a baseline"
    }

    private func footerContent(_ message: LocalizedStringKey, chevron: Bool) -> some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "heart.text.square.fill")
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.accentLight)
            Text(message)
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
            }
        }
        .padding(.horizontal, Spacing.xs)
        .contentShape(Rectangle())
    }
}

// MARK: - Snapshot types

enum HeroMetricKind: Hashable, CaseIterable {
    case recovery, sleep

    var label: LocalizedStringKey {
        switch self {
        case .recovery:  "Energy"
        case .sleep:     "Sleep"
        }
    }

    /// Glyph shown inside the ring, here and on the detail sheet, above the
    /// number. The ring alone says "a percentage of something"; this
    /// says which something, before the eye reaches the title.
    var icon: String {
        switch self {
        case .recovery:  "bolt.heart.fill"
        case .sleep:     "moon.fill"
        }
    }

    /// The ring's colour as ink: the glyph over the number and the wash
    /// behind the name on Today's trio.
    var tint: Color {
        switch self {
        case .recovery:  AppColor.ringRecoveryStart
        case .sleep:     AppColor.ringSleepStart
        }
    }

    /// Glyph on the "why it matters" medallion. Deliberately not `icon`
    /// — repeating the same symbol twelve points below itself reads as a
    /// rendering mistake.
    var explainerIcon: String {
        switch self {
        case .recovery:  "bolt.fill"
        case .sleep:     "bed.double.fill"
        }
    }

    /// Gradient stops drawn into the ring's angular gradient. The
    /// dimmed variant kicks in when the metric has no data so the
    /// "—" centre reads as inactive without being invisible.
    func gradient(active: Bool) -> [Color] {
        guard active else {
            return [AppColor.textSecondary.opacity(0.45), AppColor.textSecondary.opacity(0.25)]
        }
        switch self {
        case .recovery:
            return [AppColor.ringRecoveryStart, AppColor.ringRecoveryEnd]
        case .sleep:
            return [AppColor.ringSleepStart, AppColor.ringSleepEnd]
        }
    }
}

/// Per-ring value carrier. `progress` (0…1) drives the arc;
/// `displayPercent` is the user-facing integer the centre shows;
/// `isAvailable` is false when the input data is missing so the
/// ring degrades cleanly instead of pegging at 0%.
struct HeroMetricValue: Equatable, Sendable {
    let progress: Double
    let displayPercent: Int
    let isAvailable: Bool

    static let unavailable = HeroMetricValue(progress: 0, displayPercent: 0, isAvailable: false)

    static func percent(_ raw: Double) -> HeroMetricValue {
        let clamped = max(0, min(1, raw))
        return HeroMetricValue(
            progress: clamped,
            displayPercent: Int((clamped * 100).rounded()),
            isAvailable: true
        )
    }

    func accessibilityLabel(for kind: HeroMetricKind) -> String {
        let name: String
        switch kind {
        case .recovery:  name = String(localized: "Energy")
        case .sleep:     name = String(localized: "Sleep")
        }
        guard isAvailable else { return String(localized: "\(name), no data") }
        return String(localized: "\(name), \(displayPercent) percent")
    }
}

/// Build-once snapshot consumed by HeroMetricTrio. Constructed
/// async in HomeView so the view body stays synchronous.
struct HeroMetricSnapshot: Equatable, Sendable {
    let recovery: HeroMetricValue
    let sleep: HeroMetricValue
    let healthConnected: Bool
    /// Recovery score breakdown captured at build time so the
    /// detail sheet can show "HRV vs baseline / Sleep vs target /
    /// RHR vs baseline" without re-running the HealthKit reads.
    /// Nil when HealthKit isn't connected or the score couldn't be
    /// computed.
    let recoveryComponents: RecoveryScoreEngine.Components?
    /// Last-night sleep duration in hours, captured for the same
    /// reason — the sleep detail sheet shows "Slept N h" without a
    /// second HealthKit hop.
    let lastSleepHours: Double?
    /// The body's energy through today: it wakes at the Recovery score and
    /// drains or recharges from there. The first ring shows it, so it
    /// reads the morning's Recovery at waking and falls through the day.
    var energyDay: BodyEnergyEngine.Day?
    /// Today's body stress; nil without Health or before a watch has
    /// sent any still heart rate.
    var stressDay: StressEngine.Day?

    /// The first ring: energy now, or the morning's Recovery before the
    /// day's model has run.
    var energy: HeroMetricValue {
        guard let energyDay else { return recovery }
        return .percent(Double(energyDay.now) / 100)
    }

    func value(for kind: HeroMetricKind) -> HeroMetricValue {
        switch kind {
        case .recovery: energy
        case .sleep: sleep
        }
    }

    /// True when Recovery or Sleep are unavailable AND the user
    /// hasn't connected HealthKit. Drives the footer prompt. Once
    /// they connect, missing values come from "no recent samples"
    /// rather than "permissions denied" — different copy.
    var needsHealthConnection: Bool {
        !healthConnected && (!recovery.isAvailable || !sleep.isAvailable)
    }

    /// Connected, but Recovery or Sleep has no recent samples to score.
    var awaitsHealthData: Bool {
        healthConnected && (!recovery.isAvailable || !sleep.isAvailable)
    }

    static let empty = HeroMetricSnapshot(
        recovery: .unavailable,
        sleep: .unavailable,
        healthConnected: false,
        recoveryComponents: nil,
        lastSleepHours: nil
    )

    /// A good-but-not-perfect morning for the screenshot demo.
    static let demo = HeroMetricSnapshot(
        recovery: .percent(0.78),
        sleep: .percent(0.86),
        healthConnected: true,
        recoveryComponents: .init(hrv: 0.82, sleep: 0.86, rhr: 0.66, strainSignals: [.respiratoryRate]),
        lastSleepHours: 6.9,
        energyDay: BodyEnergyEngine.demo(),
        stressDay: StressEngine.demo()
    )

    /// What the app knows about today that moves energy: meals, water,
    /// caffeine and alcohol logged in the app, age for maximum heart rate,
    /// a workout still running, a night shift, and how check-ins have
    /// rated the model.
    struct EnergyContext: Sendable {
        var meals: [BodyEnergyEngine.Meal] = []
        /// The user has logged food lately, so an empty log means not eaten.
        var tracksFood = false
        var calorieTarget: Int?
        var waterShare: Double?
        var age: Int?
        var activeWorkoutStart: Date?
        /// Caffeine from supplements and from drinks logged in the app,
        /// in that order; Health's own log is trusted between the two
        /// when two of them hold the same cup.
        var caffeine: [[CaffeineEngine.Dose]] = []
        /// Caffeine drinks logged in the app over the week before today,
        /// for how used to caffeine the user is.
        var caffeineWeek: [CaffeineEngine.Dose] = []
        /// Alcohol logged in the app since the evening before today.
        var alcohol: [AlcoholEngine.Dose] = []
        /// Yesterday was a night shift, so a vitals rise needs the wrist
        /// temperature to count as illness.
        var afterNightShift = false
        var personal: EnergyCalibrationEngine.Personal = .identity
    }

    /// Builds the snapshot. Recovery and Sleep pull from HealthKit via
    /// `RecoveryScoreEngine`. Safe to call from `.task` in HomeView —
    /// the call sites batch their work so a scene-phase change re-runs
    /// once, not three times.
    static func build(
        healthConnected: Bool,
        sleepTargetHours: Double = RecoveryScoreEngine.defaultSleepTargetHours,
        energyContext: EnergyContext = EnergyContext()
    ) async -> HeroMetricSnapshot {
        guard healthConnected else {
            return HeroMetricSnapshot(
                recovery: .unavailable,
                sleep: .unavailable,
                healthConnected: false,
                recoveryComponents: nil,
                lastSleepHours: nil
            )
        }

        let kit = await HealthKitService.shared
        async let recentHRV  = kit.averageHRV(days: 3)
        async let baseHRV    = kit.averageHRV(days: 30)
        async let recentRHR  = kit.averageRestingHeartRate(days: 3)
        async let baseRHR    = kit.averageRestingHeartRate(days: 30)
        async let sleepHours = kit.lastNightSleepHours()
        async let vitals = kit.nightlyVitals()

        let inputs = await RecoveryScoreEngine.Inputs(
            recentHRV: recentHRV,
            baselineHRV: baseHRV,
            recentRHR: recentRHR,
            baselineRHR: baseRHR,
            lastSleepHours: sleepHours,
            sleepTargetHours: sleepTargetHours,
            strainSignals: vitals?.strainSignals ?? []
        )

        let recoveryScore = RecoveryScoreEngine.score(inputs: inputs)
        let recoveryValue: HeroMetricValue = {
            guard let s = recoveryScore else { return .unavailable }
            return .percent(Double(s.value) / 100)
        }()

        let sleepValue: HeroMetricValue = {
            guard let hours = inputs.lastSleepHours, hours > 0 else { return .unavailable }
            return .percent(hours / sleepTargetHours)
        }()

        let stressDay = await StressService.shared.today(
            extraWorkouts: Self.runningWorkout(energyContext),
            explained: StressEngine.explanations(
                meals: energyContext.meals.map { (date: $0.date, calories: $0.calories) },
                alcohol: energyContext.alcohol
            )
        )
        var energyDay: BodyEnergyEngine.Day?
        if let recoveryScore {
            energyDay = await Self.energyDay(
                startEnergy: Double(recoveryScore.value),
                restingHeartRate: inputs.recentRHR,
                sleepTargetHours: sleepTargetHours,
                stress: stressDay,
                illness: IllnessWatchEngine.watch(IllnessWatchEngine.nights(await vitals), afterNightShift: energyContext.afterNightShift),
                context: energyContext
            )
        }

        return HeroMetricSnapshot(
            recovery: recoveryValue,
            sleep: sleepValue,
            healthConnected: true,
            recoveryComponents: recoveryScore?.components,
            lastSleepHours: inputs.lastSleepHours,
            energyDay: energyDay,
            stressDay: stressDay
        )
    }

    /// A workout running in Atlas that Health doesn't hold yet.
    private static func runningWorkout(_ context: EnergyContext) -> [StressEngine.Workout] {
        guard let start = context.activeWorkoutStart else { return [] }
        return [StressEngine.Workout(start: start, end: .now, effort: nil)]
    }

    /// Runs today's energy from waking to now on Health's heart rate,
    /// workouts, naps, nights, daylight and caffeine plus the app's own
    /// meals, water and caffeine.
    @MainActor private static func energyDay(
        startEnergy: Double,
        restingHeartRate: Double?,
        sleepTargetHours: Double,
        stress: StressEngine.Day,
        illness: IllnessWatchEngine.Watch?,
        context: EnergyContext
    ) async -> BodyEnergyEngine.Day {
        let kit = HealthKitService.shared
        let now = Date()
        let calendar = Calendar.current
        let segments = await kit.recentSleepSegments()
        let night = SleepScoreEngine.lastNight(from: segments, now: now)
        let wake = night?.end ?? BodyEnergyEngine.assumedWake(now: now, calendar: calendar)
        async let heartRate = kit.workoutHeartRate(from: wake, to: now)
        async let healthWorkouts = kit.trainingLoadWorkouts(since: wake)
        async let latestResting = kit.latestRestingHeartRate()
        // Caffeine from before waking is mostly gone, but a late cup
        // still counts at bedtime.
        async let healthCaffeine = kit.caffeineReadings(from: wake.addingTimeInterval(-12 * 3600), to: now)
        let today = calendar.startOfDay(for: now)
        let weekAgo = calendar.date(byAdding: .day, value: -CaffeineEngine.habitDays, to: today) ?? today
        async let healthCaffeineWeek = kit.caffeineReadings(from: weekAgo, to: today)
        async let healthAlcohol = kit.alcoholReadings(from: wake.addingTimeInterval(-18 * 3600), to: now)
        async let daylight = kit.daylightReadings(from: wake, to: now)
        async let week = kit.sleepSegments(nights: 7)

        var workouts = await healthWorkouts.map {
            BodyEnergyEngine.Workout(start: $0.start, end: $0.start.addingTimeInterval($0.minutes * 60), effort: $0.effort)
        }
        if let start = context.activeWorkoutStart, start < now {
            workouts.append(.init(start: max(start, wake), end: now, effort: nil))
        }
        var inputs = BodyEnergyEngine.Inputs(
            wake: wake,
            startEnergy: startEnergy,
            now: now,
            heartRate: await heartRate,
            restingHeartRate: await latestResting ?? restingHeartRate,
            maxHeartRate: BodyEnergyEngine.maxHeartRate(age: context.age),
            workouts: workouts,
            naps: BodyEnergyEngine.napBouts(segments, from: wake, to: now),
            // A breakfast logged just before the watch saw waking still counts.
            meals: context.meals.filter { $0.date >= wake.addingTimeInterval(-2 * 3600) && $0.date <= now },
            tracksFood: context.tracksFood,
            calorieTarget: context.calorieTarget,
            waterShare: context.waterShare,
            bedtime: night.map { $0.start.addingTimeInterval(86_400) },
            caffeine: CaffeineEngine.merged(
                Array(context.caffeine.prefix(1))
                    + [await healthCaffeine.map { CaffeineEngine.Dose(date: $0.date, milligrams: $0.value) }]
                    + Array(context.caffeine.dropFirst())
            ),
            caffeineHabit: CaffeineEngine.habit(
                CaffeineEngine.merged([await healthCaffeineWeek.map { CaffeineEngine.Dose(date: $0.date, milligrams: $0.value) }, context.caffeineWeek]),
                days: CaffeineEngine.habitDays,
                calendar: calendar
            ),
            alcohol: AlcoholEngine.merged(
                context.alcohol,
                health: await healthAlcohol.map { AlcoholEngine.Dose(date: $0.date, grams: $0.value * AlcoholEngine.standardDrinkGrams) }
            ),
            illness: illness,
            sleepDebtHours: BodyEnergyEngine.sleepDebtHours(
                nights: SleepScoreEngine.nights(from: await week, calendar: calendar),
                lastNight: night,
                targetHours: sleepTargetHours
            ),
            daylight: await daylight.map { BodyEnergyEngine.Reading(date: $0.date, value: $0.value) },
            personal: context.personal
        )
        inputs.stress = stress.zonesBySlot
        return BodyEnergyEngine.day(inputs)
    }
}

#Preview("All present") {
    ZStack {
        AppColor.background.ignoresSafeArea()
        HeroMetricTrio(
            snapshot: HeroMetricSnapshot(
                recovery: .percent(0.85),
                sleep: .percent(0.82),
                healthConnected: true,
                recoveryComponents: .init(hrv: 0.9, sleep: 0.85, rhr: 0.6),
                lastSleepHours: 7.5
            ),
            workoutsDone: 2,
            workoutsTarget: 4
        )
        .padding(Spacing.lg)
    }
    .preferredColorScheme(.dark)
}

#Preview("No health connection") {
    ZStack {
        AppColor.background.ignoresSafeArea()
        HeroMetricTrio(
            snapshot: HeroMetricSnapshot(
                recovery: .unavailable,
                sleep: .unavailable,
                healthConnected: false,
                recoveryComponents: nil,
                lastSleepHours: nil
            ),
            workoutsDone: 0,
            workoutsTarget: 3
        )
        .padding(Spacing.lg)
    }
    .preferredColorScheme(.dark)
}
