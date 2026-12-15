import SwiftUI

/// "Your body this week" under the weekly recap: up to four facts from
/// `WeeklyBodyEngine`, each against the user's own usual, plus what
/// drained energy most when this device has that week's energy. Information,
/// never a verdict: every direction stays in neutral ink.
struct WeeklyBodySection: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let facts: [WeeklyBodyEngine.Fact]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Your body this week")
                .font(AppFont.scaled(11, weight: .semibold))
                .textCase(.uppercase)
                .tracking(1.0)
                .foregroundStyle(AppColor.textSecondary)
            ForEach(facts, id: \.kind) { fact in
                row(fact)
            }
            Text("From Apple Health, against your own usual. Information, not medical advice.")
                .font(AppFont.scaled(11))
                .foregroundStyle(AppColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ fact: WeeklyBodyEngine.Fact) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: Self.icon(fact.kind))
                .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: 40, height: 40)
                .background { Circle().fill(AppColor.textSecondary.opacity(0.15)) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(Self.headline(fact))
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Text(Self.detail(fact))
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Spacing.sm)
            Image(systemName: Self.directionSymbol(fact.direction))
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(Spacing.md)
        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Copy

    private static func headline(_ fact: WeeklyBodyEngine.Fact) -> String {
        switch fact.kind {
        case .sleep:
            return String(localized: "Sleep: \(duration(fact.value)) a night")
        case .hrv:
            return String(localized: "Overnight HRV: \(Int(fact.value.rounded())) ms")
        case .restingHeartRate:
            return String(localized: "Resting heart rate: \(Int(fact.value.rounded())) bpm")
        case .trainingLoad:
            switch fact.direction {
            case .up: return String(localized: "Training load: higher than usual")
            case .down: return String(localized: "Training load: lighter than usual")
            case .steady: return String(localized: "Training load: about your usual")
            }
        case .stress:
            return String(localized: "Stress: \(Int(fact.value.rounded())) on average")
        case .recoveryPattern:
            switch fact.factor {
            case .lateMeal: return String(localized: "After a late meal")
            case .hardTraining: return String(localized: "After a hard training day")
            case .shortSleep: return String(localized: "After a short night")
            case .lateWorkout: return String(localized: "After a late workout")
            case .lateHome: return String(localized: "After getting home late from work")
            case nil: return String(localized: "Recovery pattern")
            }
        case .energy:
            let names = (fact.drains ?? []).compactMap(BodyEnergyEngine.Factor.init(rawValue:)).map(EnergyDaySection.title)
            return String(localized: "Drained your energy most: \(names.formatted(.list(type: .and)))")
        }
    }

    private static func detail(_ fact: WeeklyBodyEngine.Fact) -> String {
        let reference = fact.reference ?? 0
        switch fact.kind {
        case .sleep:
            let change = duration(abs(fact.value - reference))
            switch fact.direction {
            case .up: return String(localized: "\(change) more than the week before")
            case .down: return String(localized: "\(change) less than the week before")
            case .steady: return String(localized: "About the same as the week before")
            }
        case .hrv:
            let normal = Int(reference.rounded())
            switch fact.direction {
            case .up: return String(localized: "Above your 28-day normal of \(normal) ms")
            case .down: return String(localized: "Below your 28-day normal of \(normal) ms")
            case .steady: return String(localized: "Close to your 28-day normal of \(normal) ms")
            }
        case .restingHeartRate:
            let normal = Int(reference.rounded())
            switch fact.direction {
            case .up: return String(localized: "Above your 28-day normal of \(normal) bpm")
            case .down: return String(localized: "Below your 28-day normal of \(normal) bpm")
            case .steady: return String(localized: "Close to your 28-day normal of \(normal) bpm")
            }
        case .trainingLoad:
            return String(localized: "\(loadText(fact.value)) vs a usual week of \(loadText(reference))")
        case .stress:
            let before = Int(reference.rounded())
            switch fact.direction {
            case .up: return String(localized: "Higher than the week before (\(before))")
            case .down: return String(localized: "Lower than the week before (\(before))")
            case .steady: return String(localized: "About the same as the week before (\(before))")
            }
        case .recoveryPattern:
            let percent = (abs(fact.value) / 100).formatted(.percent.precision(.fractionLength(0)))
            return fact.value > 0
                ? String(localized: "HRV tended to run \(percent) higher. A pattern, not proof.")
                : String(localized: "HRV tended to run \(percent) lower. A pattern, not proof.")
        case .energy:
            return String(localized: "About \(Int(fact.value.rounded())) points on an average day, from the energy model")
        }
    }

    private static func icon(_ kind: WeeklyBodyEngine.Fact.Kind) -> String {
        switch kind {
        case .sleep: "bed.double.fill"
        case .hrv: "waveform.path.ecg"
        case .restingHeartRate: "heart.fill"
        case .trainingLoad: "figure.strengthtraining.traditional"
        case .stress: "wind"
        case .recoveryPattern: "point.3.connected.trianglepath.dotted"
        case .energy: "bolt.fill"
        }
    }

    private static func directionSymbol(_ direction: WeeklyBodyEngine.Fact.Direction) -> String {
        switch direction {
        case .up: "arrow.up.right"
        case .down: "arrow.down.right"
        case .steady: "equal"
        }
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds((seconds / 60).rounded() * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private static func loadText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }

    // MARK: - Loading

    /// The week containing `referenceDate`, from Apple Health: nights,
    /// overnight HRV and resting heart rate back to the 28-day normal,
    /// the training-load weeks and the recovery patterns, all as of the
    /// week's end or now, whichever is earlier. Empty when Health has
    /// nothing readable, a locked device included.
    static func load(weekContaining referenceDate: Date, meals: [MealEntry], workSchedule: WorkSchedule?, now: Date = .now) async -> [WeeklyBodyEngine.Fact] {
        // Monday weeks, matching `WeeklySummaryEngine`'s week key.
        var calendar = Calendar(identifier: .iso8601)
        calendar.firstWeekday = 2
        guard let week = calendar.dateInterval(of: .weekOfYear, for: referenceDate) else { return [] }
        // Just inside the week, so the load summary's current week is the
        // recap week, not the one after it.
        let asOf = min(now, week.end.addingTimeInterval(-1))
        let health = HealthKitService.shared
        let days = WeeklyBodyEngine.baselineDays + Int((now.timeIntervalSince(week.start) / 86_400).rounded(.up)) + 1
        let loadSince = TrainingLoadEngine.windowStart(now: asOf, calendar: calendar) ?? week.start
        async let segments = health.sleepSegments(nights: days)
        async let hrv = health.hrvReadings(days: days)
        async let resting = health.dailyRestingHeartRate(days: days)
        async let workouts = health.trainingLoadWorkouts(since: loadSince)

        let nights = SleepScoreEngine.nights(from: await segments, calendar: calendar)
        let restingByDay = await resting.map { NightlyVitalsEngine.Reading(date: $0.date, value: $0.value) }
        let patterns = await RecoveryPatternsSection.load(meals: meals, workSchedule: workSchedule, now: asOf)
        // Scored against today's normal; the last 30 days cover the recap
        // week and the one before.
        let stress = await StressService.shared.history(now: now).days
        let inputs = WeeklyBodyEngine.Inputs(
            nights: nights,
            hrv: NightlyVitalsEngine.duringSleep(await hrv, nights: nights, calendar: calendar),
            restingHeartRate: NightlyVitalsEngine.perWakeDay(restingByDay, calendar: calendar),
            trainingLoad: TrainingLoadEngine.summary(workouts: await workouts, now: asOf, calendar: calendar),
            recoveryPatterns: patterns,
            stressDays: stress,
            weekIsOver: now >= week.end
        )
        return WeeklyBodyEngine.facts(inputs, weekStart: week.start, calendar: calendar)
    }

    /// What drained energy most in the week starting `weekStart`
    /// (`yyyy-MM-dd`), from this device's energy history.
    static func energyFact(weekStart: String) -> WeeklyBodyEngine.Fact? {
        var calendar = Calendar(identifier: .iso8601)
        calendar.firstWeekday = 2
        guard let start = DayKey.date(dashed: weekStart, calendar: calendar),
              let end = calendar.date(byAdding: .day, value: 7, to: start) else { return nil }
        let days = EnergyHistory.days(EnergyHistory.days(), in: start..<end, calendar: calendar)
        return WeeklyBodyEngine.energyFact(days, thisWeek: start..<end)
    }
}
