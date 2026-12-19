import XCTest
@testable import Peptide

/// "Is it working?" facts for the weekly recap and Ask Winday: each one
/// only with data.
final class WeeklyBehaviorEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Wednesday 2026-12-16 12:00 UTC; its ISO week starts Monday the 14th.
    private var now: Date { date(day: 16, hour: 12) }

    private func date(month: Int = 12, day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func closedDay(_ day: Int, score: Int, closed: Bool = true) -> WinsDay {
        var wins = WinsDay(day: date(day: day), calendar: calendar)
        wins.dayResult = DayResult(score: score, band: .good, credits: [], closedAt: closed ? date(day: day, hour: 21) : nil)
        return wins
    }

    private func intention(_ wish: WeeklyIntention.Wish, weekOf day: Date) -> WeeklyIntention {
        WeeklyIntention(
            weekKey: WeeklyIntentionEngine.weekKey(for: day, calendar: calendar),
            weekStart: WeeklyIntentionEngine.week(containing: day, calendar: calendar)!.lowerBound,
            wish: wish,
            obstacle: .tooTired,
            planIndex: 0,
            setAt: day
        )
    }

    private func session(day: Int, month: Int = 12, kg: Double, exerciseID: String = "Barbell_Squat") -> WorkoutSession {
        let start = date(month: month, day: day, hour: 8)
        return WorkoutSession(startedAt: start, finishedAt: start.addingTimeInterval(3_600), exercises: [
            WorkoutExerciseEntry(exerciseID: exerciseID, index: 0, sets: [
                SetEntry(index: 1, weightKg: kg, reps: 1, completed: true),
            ]),
        ])
    }

    private func facts(_ inputs: WeeklyBehaviorEngine.Inputs) -> WeeklyBehaviorEngine.Facts? {
        WeeklyBehaviorEngine.facts(inputs, weekOf: now, now: now, calendar: calendar)
    }

    func test_facts_noData_isNil() {
        XCTAssertNil(facts(.init()))
    }

    func test_dayScore_closedDaysThisAndLastWeek_averagesEachWeek() {
        let days = [
            closedDay(14, score: 70),
            closedDay(15, score: 81),
            closedDay(16, score: 10, closed: false),
            closedDay(9, score: 60),
        ]

        let score = facts(.init(days: days))?.dayScore

        XCTAssertEqual(score, WeeklyBehaviorEngine.DayScore(average: 76, closedDays: 2, previousAverage: 60))
    }

    func test_dayScore_noClosedDayLastWeek_hasNoPreviousAverage() {
        let score = facts(.init(days: [closedDay(14, score: 70)]))?.dayScore
        XCTAssertEqual(score?.average, 70)
        XCTAssertNil(score?.previousAverage)
    }

    func test_habitsDone_todayStillOpen_countsOnlyDaysGoneBy() {
        let habit = Habit(name: "Walk", iconSymbol: "figure.walk", tintHex: 0x00FF00, createdAt: date(day: 1))
        let entries = [HabitEntry(habitId: habit.id, date: date(day: 14), calendar: calendar)]

        let done = facts(.init(habits: [habit], habitEntries: entries))?.habitsDone

        XCTAssertEqual(done, 0.5, "Monday done, Tuesday missed, Wednesday not over yet")
    }

    func test_plan_sessions_countsTheWeeksTrainingDays() {
        var inputs = WeeklyBehaviorEngine.Inputs(intention: intention(.init(kind: .sessions, count: 3), weekOf: now))
        inputs.planFacts.workoutDates = [date(day: 14, hour: 8), date(day: 15, hour: 8), date(day: 12, hour: 8)]

        let plan = facts(inputs)?.plan

        XCTAssertEqual(plan, WeeklyBehaviorEngine.Plan(kind: .sessions, target: 3, done: 2))
    }

    func test_plan_stepsWithoutHealthCount_hasGoalButNoCount() {
        let inputs = WeeklyBehaviorEngine.Inputs(
            intention: intention(.init(kind: .steps, count: 5, stepGoal: 8_000), weekOf: now)
        )

        let plan = facts(inputs)?.plan

        XCTAssertEqual(plan?.target, 5)
        XCTAssertNil(plan?.done)
    }

    func test_plan_madeForAnotherWeek_isLeftOut() {
        let inputs = WeeklyBehaviorEngine.Inputs(
            intention: intention(.init(kind: .sessions, count: 3), weekOf: date(day: 7, hour: 12))
        )
        XCTAssertNil(facts(inputs))
    }

    func test_weightChange_usesTheSmoothedTrendTheCheckInShows() {
        let weights = [
            WeightEntry(date: date(day: 15, hour: 7), kg: 80),
            WeightEntry(date: date(day: 5, hour: 7), kg: 81),
        ]

        let change = facts(.init(weights: weights))?.weightChangeKg

        let shown = WeeklyCheckInEngine.week(0, before: now, calendar: calendar).flatMap { thisWeek in
            WeeklyCheckInEngine.week(1, before: now, calendar: calendar).flatMap { lastWeek in
                WeightTrendEngine.weeklyChange(
                    WeightTrendEngine.points(weights, since: date(day: 1), calendar: calendar),
                    thisWeek: thisWeek, lastWeek: lastWeek, calendar: calendar
                )
            }
        }
        XCTAssertNotNil(change)
        XCTAssertEqual(change ?? 0, shown ?? 1, accuracy: 0.05)
        XCTAssertLessThan(change ?? 1, 0)
        XCTAssertGreaterThan(change ?? -2, -1)
    }

    func test_weightChange_onlyThisWeek_isLeftOut() {
        XCTAssertNil(facts(.init(weights: [WeightEntry(date: date(day: 15, hour: 7), kg: 80)])))
    }

    func test_topLift_mostTrainedLift_measuredFromFirstWorkoutInFourWeeks() {
        let sessions = [
            session(day: 1, month: 11, kg: 90),
            session(day: 24, month: 11, kg: 100),
            session(day: 1, kg: 105),
            session(day: 15, kg: 110),
            session(day: 10, kg: 60, exerciseID: "Barbell_Bench_Press"),
        ]

        let lift = facts(.init(sessions: sessions))?.topLift

        XCTAssertEqual(lift?.exerciseID, "Barbell_Squat")
        XCTAssertEqual(lift?.latestKg ?? 0, 110, accuracy: 0.001)
        XCTAssertEqual(lift?.changeKg ?? 0, 10, accuracy: 0.001)
    }

    func test_topLift_encodedForTheRecap_leavesTheExerciseOut() throws {
        let lift = WeeklyBehaviorEngine.Lift(exerciseID: "Barbell_Squat", latestKg: 110, changeKg: 10)
        let json = String(decoding: try JSONEncoder().encode(lift), as: UTF8.self)
        XCTAssertFalse(json.contains("Barbell_Squat"))
        XCTAssertTrue(json.contains("changeKg"))
    }

    func test_behaviorLines_allFacts_oneShortLineEach() {
        let week = WeeklyBehaviorEngine.Facts(
            dayScore: .init(average: 72, closedDays: 4, previousAverage: 65),
            habitsDone: 0.8,
            plan: .init(kind: .protein, target: 5, done: 5),
            weightChangeKg: -0.43,
            topLift: .init(exerciseID: "Barbell_Squat", latestKg: 102.5, changeKg: 5)
        )

        let lines = BiologyBriefEngine.behaviorLines(week, liftName: "Squat", unit: .metric)

        XCTAssertEqual(lines, [
            "Day score this week (0-100, how much of the user's own daily plan they did): average 72 over 4 closed days; last week 65.",
            "Habits this week: 80% of due habit days done.",
            "This week's plan (the user's own goal): protein target reached on 5 days; goal reached.",
            "Weight: last 7 days' average 0.4 kg lower than the 7 days before.",
            "Most-trained lift, last 4 weeks: Squat, estimated 1-rep max 102.5 kg, +5 kg since the first of those workouts.",
        ])
    }

    func test_longTermLines_withoutThisWeek_addNoBehaviorLines() {
        let lines = BiologyBriefEngine.longTermLines(.init(), unit: .metric, now: now, calendar: calendar)
        XCTAssertTrue(lines.isEmpty)
    }
}
