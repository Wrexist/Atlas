import Foundation

/// Condenses the last week of nutrition into the few numbers the diet
/// coach chat needs — targets, average intake, protein adherence and the
/// weight trend — and renders them as a compact brief for the system
/// prompt. Only these aggregates leave the device, never meal names.
enum NutritionCoachEngine {

    struct Summary: Equatable, Sendable {
        let days: Int
        /// Days in the window logged in full: at least
        /// `AdaptiveTDEEEngine.minLoggedDayKcal`, as the expenditure
        /// estimate counts them.
        let loggedDays: Int
        let targets: NutritionTargets?
        let averageCalories: Int?
        let averageProteinG: Int?
        let averageCarbsG: Int?
        let averageFatG: Int?
        /// Logged days that reached the protein target.
        let proteinDaysHit: Int
        /// Last minus first weigh-in within `weightWindowDays`.
        let weightChangeKg: Double?
        let weightSpanDays: Int?
        /// The adaptive targets' own estimate: maintenance calories and the
        /// smoothed weight trend, so the coach and the rings agree.
        var expenditure: AdaptiveTDEEEngine.Estimate?
        /// The planned phase (lose, maintain, gain) and its weekly rate.
        var phase: DietPhase?
        /// Whether the saved targets move with the estimate.
        var targetsFollowEstimate = false
        /// The window's fiber average a day, when low
        /// (`MicronutrientEngine.lowWeeklyFiber`).
        var lowFiberG: Double?
        /// Window days left out: paused or marked incomplete
        /// (`UncountedDaysEngine`).
        var uncountedDays = 0
        /// Window days with something logged but too little to be a full
        /// day (a lone coffee), left out of the averages.
        var partialLogDays = 0
    }

    static let weightWindowDays = 14

    static func summary(
        of profile: UserProfile,
        expenditure: AdaptiveTDEEEngine.Estimate? = nil,
        targetsFollowEstimate: Bool = false,
        days: Int = 7,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Summary {
        let today = calendar.startOfDay(for: now)
        // The `days` complete days before today. Today's log is still
        // partial, so a lunchtime breakfast would read as a full day and
        // pull the averages down (as AdaptiveTDEEEngine also avoids).
        let fullWindow = (0..<max(days, 0)).compactMap { calendar.date(byAdding: .day, value: -($0 + 1), to: today) }
        let uncounted = UncountedDaysEngine.intakeDayKeys(of: profile)
        let window = fullWindow.filter { !UncountedDaysEngine.contains(uncounted, $0, calendar: calendar) }
        let consumed = window
            .map { LifestyleDataLogic.consumption(in: profile, for: $0, calendar: calendar) }
            .filter { $0.caloriesKcal > 0 }
        let logged = consumed.filter { $0.caloriesKcal >= AdaptiveTDEEEngine.minLoggedDayKcal }

        func average(_ value: (DailyConsumption) -> Int) -> Int? {
            guard !logged.isEmpty else { return nil }
            return Int((Double(logged.map(value).reduce(0, +)) / Double(logged.count)).rounded())
        }

        let proteinTarget = profile.nutritionTargets?.proteinG
        let proteinDaysHit = proteinTarget.map { target in
            logged.filter { $0.proteinG >= target }.count
        } ?? 0

        let weightCutoff = calendar.date(byAdding: .day, value: -weightWindowDays, to: today) ?? today
        let settling = UncountedDaysEngine.weighInDayKeys(of: profile, calendar: calendar)
        let weights = profile.weightHistory
            .filter { $0.date >= weightCutoff && $0.date <= now }
            .filter { !UncountedDaysEngine.contains(settling, $0.date, calendar: calendar) }
            .sorted { $0.date < $1.date }
        let weightTrend: (change: Double, span: Int)? = {
            guard let first = weights.first, let last = weights.last, weights.count >= 2 else { return nil }
            let span = calendar.dateComponents([.day], from: first.date, to: last.date).day ?? 0
            return (last.kg - first.kg, span)
        }()

        return Summary(
            days: days,
            loggedDays: logged.count,
            targets: profile.nutritionTargets,
            averageCalories: average(\.caloriesKcal),
            averageProteinG: average(\.proteinG),
            averageCarbsG: average(\.carbsG),
            averageFatG: average(\.fatG),
            proteinDaysHit: proteinDaysHit,
            weightChangeKg: weightTrend?.change,
            weightSpanDays: weightTrend?.span,
            expenditure: expenditure,
            phase: profile.dietPhase,
            targetsFollowEstimate: targetsFollowEstimate,
            lowFiberG: MicronutrientEngine.lowWeeklyFiber(window.map {
                LifestyleDataLogic.mealEntries(in: profile, for: $0, calendar: calendar)
            }),
            uncountedDays: fullWindow.count - window.count,
            partialLogDays: consumed.count - logged.count
        )
    }

    /// Plain-text brief appended to the coach's system prompt. Every line
    /// says what's missing rather than inventing a zero.
    static func brief(_ summary: Summary, unit: MeasurementUnit) -> String {
        var lines: [String] = []
        if let targets = summary.targets {
            lines.append("Daily targets: \(targets.calories) kcal, protein \(targets.proteinG) g, carbs \(targets.carbsG) g, fat \(targets.fatG) g.")
        } else {
            lines.append("Daily targets: not set.")
        }
        lines.append("Fully logged days: \(summary.loggedDays) of \(summary.days).")
        if summary.partialLogDays > 0 {
            lines.append("Days with only a partial log (under \(AdaptiveTDEEEngine.minLoggedDayKcal) kcal), left out of these numbers: \(summary.partialLogDays).")
        }
        if summary.uncountedDays > 0 {
            lines.append("Days left out of these numbers (paused or marked incomplete by the user): \(summary.uncountedDays).")
        }
        if let calories = summary.averageCalories,
           let protein = summary.averageProteinG,
           let carbs = summary.averageCarbsG,
           let fat = summary.averageFatG {
            lines.append("Average on logged days: \(calories) kcal, protein \(protein) g, carbs \(carbs) g, fat \(fat) g.")
        } else {
            lines.append("Average intake: no fully logged days this week.")
        }
        if let targets = summary.targets, summary.loggedDays > 0 {
            lines.append("Protein target (\(targets.proteinG) g) reached on \(summary.proteinDaysHit) of \(summary.loggedDays) logged days.")
        }
        if let fiber = summary.lowFiberG {
            lines.append("Fiber: \(Int(fiber.rounded())) g a day on fully logged days, under \(Int(MicronutrientEngine.lowFiberG)) g.")
        }
        if let phase = summary.phase {
            lines.append(phaseLine(phase))
        }
        if let estimate = summary.expenditure {
            lines.append(estimate.source == .adaptive
                ? "Estimated maintenance: \(estimate.kcal) kcal a day, measured from \(estimate.intakeDays) logged days and the weight trend."
                    + (summary.targetsFollowEstimate ? " The targets above follow it." : "")
                : "Estimated maintenance: \(estimate.kcal) kcal a day, from the body-stats formula (not enough logs yet to measure it).")
        }
        if let perWeek = summary.expenditure?.weightChangeKgPerWeek {
            // The same smoothed, outlier-clamped trend the adaptive targets use;
            // two raw weigh-ins swing with water and would contradict them.
            let rate = abs(unit.weightForDisplay(perWeek)) < 0.05 ? "stable" : formattedWeightChange(perWeek, unit: unit) + " a week"
            lines.append("Weight trend: \(rate) (smoothed over \(AdaptiveTDEEEngine.windowDays) days).")
        } else if let change = summary.weightChangeKg, let span = summary.weightSpanDays {
            lines.append("Weight trend: \(formattedWeightChange(change, unit: unit)) over \(span) days (first to last weigh-in, unsmoothed).")
        } else {
            lines.append("Weight trend: not enough weigh-ins in the last \(weightWindowDays) days.")
        }
        return lines.joined(separator: "\n")
    }

    private static func phaseLine(_ phase: DietPhase) -> String {
        let rate = (phase.weeklyFraction * 100).formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX")))
        switch phase.direction {
        case .lose:     return "Plan: lose weight at \(rate)% of body weight a week."
        case .gain:     return "Plan: gain weight at \(rate)% of body weight a week."
        case .maintain: return "Plan: maintain weight."
        }
    }

    static func formattedWeightChange(_ kg: Double, unit: MeasurementUnit) -> String {
        String(format: "%+.1f", unit.weightForDisplay(kg)) + " " + unit.weightSuffix
    }
}
