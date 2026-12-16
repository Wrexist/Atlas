import XCTest
@testable import Peptide

@MainActor
final class BiologyBriefEngineTests: XCTestCase {

    private let inputs = BiologicalAgeEngine.Inputs(
        chronologicalAge: 40, hrvMedian30d: 60, rhrMedian30d: 52,
        sleepHoursMedian30d: 7.8, healthDataDays: 30
    )

    func test_brief_unlocked_carriesEstimateDriversAndMissing() throws {
        let estimate = try XCTUnwrap(BiologicalAgeEngine.estimate(inputs: inputs))
        let resolved = BioAgeStateResolver.Resolved(
            state: .unlocked(estimate: estimate), chronologicalAge: 40, inputs: inputs
        )

        let brief = BiologyBriefEngine.brief(resolved, unit: .metric)

        XCTAssertTrue(brief.contains("Biological Age: \(BioAgeFormat.age(estimate.biologicalAge))"))
        XCTAssertTrue(brief.contains("chronological age 40"))
        XCTAssertTrue(brief.contains("- HRV: 60 ms"))
        XCTAssertTrue(brief.contains("Not available:"))
        XCTAssertTrue(brief.contains("Cardio fitness"), "VO2 max had no reading, so it is listed as missing")
    }

    func test_brief_building_stillListsSignalsFromInputs() {
        let resolved = BioAgeStateResolver.Resolved(
            state: .building(days: 9, requiredDays: 15), chronologicalAge: 40, inputs: inputs
        )

        let brief = BiologyBriefEngine.brief(resolved, unit: .metric)

        XCTAssertTrue(brief.hasPrefix("No Biological Age yet: 9 of 15 days needed for a first estimate"))
        XCTAssertTrue(brief.contains("- Resting heart rate: 52 bpm"))
    }

    func test_brief_buildingWithoutDayTarget_saysMoreSignalsAreNeeded() {
        let resolved = BioAgeStateResolver.Resolved(
            state: .building(days: 9, requiredDays: nil), chronologicalAge: 40, inputs: inputs
        )

        let brief = BiologyBriefEngine.brief(resolved, unit: .metric)

        XCTAssertTrue(brief.hasPrefix("No Biological Age yet: more signals are needed for a first estimate"))
        XCTAssertFalse(brief.contains("of 30 days"))
    }

    func test_brief_trend_namesFirstAndLastPoints() throws {
        let estimate = try XCTUnwrap(BiologicalAgeEngine.estimate(inputs: inputs))
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let resolved = BioAgeStateResolver.Resolved(
            state: .unlocked(estimate: estimate), chronologicalAge: 40, inputs: inputs,
            trend: [.init(date: start, biologicalAge: 39.0),
                    .init(date: start.addingTimeInterval(7 * 86_400), biologicalAge: 37.5)]
        )

        let brief = BiologyBriefEngine.brief(resolved, unit: .metric)

        XCTAssertTrue(brief.contains("Trend: \(BioAgeFormat.age(39.0)) on"))
        XCTAssertTrue(brief.contains("\(BioAgeFormat.age(37.5)) on"))
    }

    func test_brief_locked_saysNothingIsAvailable() {
        let brief = BiologyBriefEngine.brief(.init(state: .locked, chronologicalAge: 35), unit: .metric)
        XCTAssertTrue(brief.hasPrefix("No Biological Age available."))
    }

    // MARK: - Journal

    /// 2025-10-09 00:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_759_968_000)

    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Noon UTC on the offset day.
    private func day(_ offset: Int) -> Date {
        now.addingTimeInterval(Double(offset) * 86_400 + 12 * 3600)
    }

    func test_brief_journal_listsRecentDaysOldestFirst() {
        let journal = [
            HealthJournalEntry(day: day(-1), mood: .good, note: "Slept well", calendar: utc),
            HealthJournalEntry(day: day(-3), mood: .low, calendar: utc),
            HealthJournalEntry(day: day(-20), mood: .awful, note: "Too old", calendar: utc),
        ]

        let brief = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35), unit: .metric, journal: journal, now: now, calendar: utc
        )

        XCTAssertTrue(brief.contains("Health journal"))
        XCTAssertTrue(brief.contains("- 2025-10-06: mood 2/5\n- 2025-10-08: mood 4/5 — \"Slept well\""))
        XCTAssertFalse(brief.contains("Too old"))
    }

    func test_brief_journal_cutsLongNotes() {
        let note = String(repeating: "a", count: 1_000)
        let brief = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35), unit: .metric,
            journal: [HealthJournalEntry(day: day(0), mood: .okay, note: note, calendar: utc)], now: now, calendar: utc
        )
        XCTAssertTrue(brief.contains(String(repeating: "a", count: BiologyBriefEngine.journalNoteLimit) + "\""))
        XCTAssertFalse(brief.contains(String(repeating: "a", count: BiologyBriefEngine.journalNoteLimit + 1)))
    }

    func test_recentJournal_onlyOldCheckIns_isEmpty() {
        let old = OutcomeEntry(date: day(-60), energy: 3, sleepQuality: 3, recovery: 3, mood: 4, focus: 3)

        let recent = BiologyBriefEngine.recentJournal(
            journal: [HealthJournalEntry(day: day(-30), mood: .low, calendar: utc)],
            outcomes: [old], now: now, calendar: utc
        )

        XCTAssertTrue(recent.isEmpty, "Nothing in the last two weeks means nothing to find patterns in")
    }

    func test_brief_healthMoodOnEmptyDay_listedAndMarkedFromAppleHealth() {
        let journal = [HealthJournalEntry(day: day(-1), mood: .good, note: "Slept well", calendar: utc)]
        let moods = [
            HealthMood(date: day(-2), kind: .daily, valence: -0.4, labels: ["Stressed"]),
            HealthMood(date: day(-1), kind: .daily, valence: -0.9, labels: ["Sad"]),
            HealthMood(date: day(-20), kind: .daily, valence: 0.9, labels: ["Too old"]),
        ]

        let brief = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35), unit: .metric,
            journal: journal, healthMoods: moods, now: now, calendar: utc
        )

        XCTAssertTrue(brief.contains(
            "- 2025-10-07: mood 2/5 from Apple Health State of Mind (Stressed)\n- 2025-10-08: mood 4/5 — \"Slept well\""
        ))
        XCTAssertFalse(brief.contains("Sad"), "A day with a Winday entry keeps Winday's mood")
        XCTAssertFalse(brief.contains("Too old"))
    }

    func test_recentHealthDays_checkInDay_isLeftToAtlas() {
        let checkIn = OutcomeEntry(date: day(-1), energy: 3, sleepQuality: 3, recovery: 3, mood: 4, focus: 3)
        let moods = [
            HealthMood(date: day(-1), kind: .daily, valence: -0.9, labels: []),
            HealthMood(date: day(-3), kind: .momentary, valence: 0.3, labels: []),
        ]

        let days = BiologyBriefEngine.recentHealthDays(
            journal: [], outcomes: [checkIn], healthMoods: moods, now: now, calendar: utc
        )

        XCTAssertEqual(days.map(\.mood), [.good])
    }

    func test_brief_noJournal_hasNoJournalSection() {
        let brief = BiologyBriefEngine.brief(.init(state: .locked, chronologicalAge: 35), unit: .metric, now: now)
        XCTAssertFalse(brief.contains("Health journal"))
    }

    // MARK: - Health readings

    func test_brief_readings_carryVitalsHeartMovementAndLoad() {
        let vitals = NightlyVitalsEngine.Summary(night: now, isLastNight: true, vitals: [
            .init(metric: .respiratoryRate, value: 17, range: 13...15, median: 14, status: .high),
            .init(metric: .oxygenSaturation, value: 96, range: nil, median: nil, status: .calibrating(nights: 3)),
        ])
        let heart = HeartFitnessEngine.Summary(
            cardioFitness: .init(latest: 47.6, date: now, change: 1.4, changeSince: now.addingTimeInterval(-41 * 86_400), betterThan: 78),
            recovery: nil,
            walking: nil
        )
        let movement = MovementEngine.Summary(today: nil, week: [
            .init(date: now, exerciseMinutes: 40, exerciseGoal: 30, standHours: 10, standGoal: 12),
            .init(date: now.addingTimeInterval(86_400), exerciseMinutes: 20, exerciseGoal: 30, standHours: 9, standGoal: 12),
        ])

        let trainingLoad = TrainingLoadEngine.Summary(
            weeks: [
                .init(start: now.addingTimeInterval(-7 * 86_400), load: 900.4, minutes: 150, workouts: 3),
                .init(start: now, load: 420, minutes: 60, workouts: 1),
            ],
            usual: 880,
            trend: .steady,
            estimatedEfforts: 1
        )

        let brief = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35),
            unit: .metric,
            readings: .init(vitals: vitals, heart: heart, movement: movement, trainingLoad: trainingLoad)
        )

        XCTAssertTrue(brief.contains("Overnight vitals, last night"))
        XCTAssertTrue(brief.contains("above range"))
        XCTAssertTrue(brief.contains("still calibrating, 3 earlier nights"))
        XCTAssertTrue(brief.contains("VO2 max 47.6 (+1.4 over 41 days), better than 78%"))
        XCTAssertTrue(brief.contains("exercise goal met on 1 of 2 days with data, average 40 exercise minutes a day on finished days"),
                      "Today is still running, so only the finished day counts toward the average")
        XCTAssertTrue(brief.contains("last is this week so far: 900, 420; usual week 880; workouts without an effort rating, counted at the user's average effort: 1"))
        XCTAssertFalse(brief.contains("Sleep:"), "No sleep summary was passed")
    }

    func test_brief_lateMealFinding_carriesMediansAndCounts() {
        let finding = LateMealSleepEngine.Finding(
            metric: .asleep, lateMedian: 5.5 * 3600, otherMedian: 6 * 3600 + 10 * 60, lateNights: 6, otherNights: 14
        )
        let found = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35), unit: .metric, readings: .init(lateMeal: .found(finding))
        )
        let learning = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35), unit: .metric,
            readings: .init(lateMeal: .learning(lateNights: 2, otherNights: 9))
        )

        XCTAssertTrue(found.contains("median time asleep 5 h 30 min after late meals vs 6 h 10 min otherwise (6 vs 14 nights)"))
        XCTAssertTrue(found.contains("not causation"))
        XCTAssertFalse(learning.contains("Late meals"), "Too few nights to say anything")
    }

    func test_brief_recoveryPatterns_carryPercentAndCountsButNotWhileLearning() {
        let effect = RecoveryDriversEngine.Effect(
            factor: .lateMeal, deltaMs: -4.6, percent: -9.8, withNights: 11, withoutNights: 30
        )
        let found = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35), unit: .metric,
            readings: .init(recoveryPatterns: .patterns([effect], baseline: 47))
        )
        let learning = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35), unit: .metric,
            readings: .init(recoveryPatterns: .learning(nights: 3, needed: 8))
        )

        XCTAssertTrue(found.contains("median HRV of 47 ms: after a last meal under 3 h before sleep −10% (−4.6 ms; 11 vs 30 nights)"))
        XCTAssertTrue(found.contains("not causation"))
        XCTAssertFalse(learning.contains("Recovery patterns"), "Too few nights to say anything")
    }

    func test_brief_noClearPattern_namesOnlyTheComparedHabits() {
        let brief = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35), unit: .metric,
            readings: .init(recoveryPatterns: .noClearPattern(baseline: 47, compared: [.lateMeal]))
        )

        XCTAssertTrue(brief.contains("none of these differed by 5% or more: after a last meal under 3 h before sleep."))
        XCTAssertTrue(brief.contains("Other habits have too few nights to compare yet."))
        XCTAssertFalse(brief.contains("hard training day"))
    }

    // MARK: - Today

    func test_todayLines_lighterTrainingDayWithShiftFoodAndSupplements() {
        let lines = BiologyBriefEngine.todayLines(.init(
            isTrainingDay: true,
            lighterDay: .lateShift,
            readiness: .init(level: .low, reason: .hrvBelowBaseline),
            shift: WorkSchedule.Shift(start: 7 * 60, end: 16 * 60, breakStart: nil, breakMinutes: 0),
            caloriesEaten: 900, calorieTarget: 2400,
            proteinEatenG: 60, proteinTargetG: 160,
            supplements: ["Creatine", "Vitamin D"]
        ))
        XCTAssertEqual(lines, [
            "Today: a training day, planned short and light (late shift yesterday).",
            "Workout readiness from HRV, resting heart rate, sleep and vitals: low (HRV below baseline).",
            "Work today: shift 07:00–16:00.",
            "Eaten so far today: 900 of 2400 kcal, protein 60 of 160 g.",
            "Supplements on the user's list: Creatine, Vitamin D.",
        ])
    }

    func test_todayLines_restDayWithoutData_saysOnlyThePlan() {
        let lines = BiologyBriefEngine.todayLines(.init(
            isTrainingDay: false, lighterDay: .lowEnergy, readiness: .unknown, shift: nil,
            caloriesEaten: 0, calorieTarget: nil, proteinEatenG: 0, proteinTargetG: nil
        ))
        XCTAssertEqual(lines, ["Today: a rest day."])
    }

    func test_todayLines_pausedDay_tellsTheModelNotToPush() {
        let lines = BiologyBriefEngine.todayLines(.init(
            isTrainingDay: false, lighterDay: nil, readiness: .unknown, shift: nil,
            caloriesEaten: 0, calorieTarget: nil, proteinEatenG: 0, proteinTargetG: nil, pause: .sick
        ))
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[1].contains("(sick)"), lines[1])
    }

    func test_stressLines_trendNamesDaysAveragesAndComparisons() {
        let days = (0..<14).map {
            StressTrendEngine.DaySummary(date: Date(timeIntervalSince1970: Double($0) * 86_400), average: 40 + $0 % 2 * 10, highMinutes: 0)
        }
        let trend = StressTrendEngine.Summary(
            days: days, average: 45,
            comparisons: [.init(factor: .work, with: 50, without: 40)]
        )
        let lines = BiologyBriefEngine.stressLines(trend: trend, today: nil)
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("not a diagnosis"))
        XCTAssertTrue(lines[0].contains("average 45"))
        XCTAssertTrue(lines[0].contains("workdays 50 vs days off 40"))
    }

    func test_stressLines_withoutData_isEmpty() {
        XCTAssertEqual(BiologyBriefEngine.stressLines(trend: nil, today: nil), [])
    }
}
