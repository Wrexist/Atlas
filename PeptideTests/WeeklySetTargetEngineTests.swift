import XCTest
@testable import Peptide

@MainActor
final class WeeklySetTargetEngineTests: XCTestCase {

    private static let curl = "Dumbbell_Bicep_Curl"
    private static let bench = "Barbell_Bench_Press_-_Medium_Grip"

    private var library: ExerciseLibrary { ExerciseLibrary.shared }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    override func setUp() async throws {
        try await super.setUp()
        await ExerciseLibrary.shared.load()
    }

    // MARK: - Week boundaries

    func test_week_sundayInSundayFirstLocale_startsOnPreviousMonday() {
        var sundayFirst = calendar
        sundayFirst.firstWeekday = 1
        let sunday = date(2026, 12, 13, hour: 21)

        let week = WeeklySetTargetEngine.week(containing: sunday, calendar: sundayFirst)

        XCTAssertEqual(week?.start, date(2026, 12, 7))
        XCTAssertEqual(week?.end, date(2026, 12, 14))
    }

    func test_weeklySets_sundaySessionOnMonday_isLastWeek() {
        let monday = date(2026, 12, 14, hour: 8)
        let sunday = session(at: date(2026, 12, 13, hour: 20), exerciseID: Self.curl, workingSets: 4)

        XCTAssertTrue(sets([sunday], now: monday).isEmpty)
    }

    func test_weeklySets_mondayMorningSession_countsThisWeek() {
        let monday = date(2026, 12, 14, hour: 8)
        let early = session(at: date(2026, 12, 14, hour: 0, minute: 5), exerciseID: Self.curl, workingSets: 4)

        XCTAssertGreaterThan(sets([early], now: monday)[.biceps] ?? 0, 0)
    }

    func test_weeklySets_sessionAfterNow_isIgnored() {
        let now = date(2026, 12, 9, hour: 12)
        let later = session(at: date(2026, 12, 10, hour: 9), exerciseID: Self.curl, workingSets: 4)

        XCTAssertTrue(sets([later], now: now).isEmpty)
    }

    func test_weeklySets_acrossDSTWeek_countsWholeWeek() {
        // Stockholm leaves summer time on Sunday 2026-10-25.
        let sunday = date(2026, 10, 25, hour: 18)
        let monday = session(at: date(2026, 10, 19, hour: 7), exerciseID: Self.curl, workingSets: 3)
        let saturday = session(at: date(2026, 10, 24, hour: 10), exerciseID: Self.curl, workingSets: 3)

        let both = sets([monday, saturday], now: sunday)[.biceps]
        let one = sets([saturday], now: sunday)[.biceps]

        XCTAssertNotNil(both)
        XCTAssertGreaterThan(both ?? 0, one ?? 0)
    }

    // MARK: - Counting rules

    func test_weeklySets_warmupSets_areNotCounted() {
        let now = date(2026, 12, 9, hour: 20)
        let plain = session(at: date(2026, 12, 9, hour: 9), exerciseID: Self.curl, workingSets: 3)
        let warmedUp = session(at: date(2026, 12, 9, hour: 9), exerciseID: Self.curl, workingSets: 3, warmupSets: 4)

        XCTAssertEqual(sets([warmedUp], now: now), sets([plain], now: now))
    }

    func test_weeklySets_secondaryMuscles_matchSessionBuilderCredit() {
        let now = date(2026, 12, 9, hour: 20)
        let bench = session(at: date(2026, 12, 8, hour: 9), exerciseID: Self.bench, workingSets: 10)

        let result = sets([bench], now: now)
        let heads = WeeklyMuscleHeatmap.frequencies(from: [bench], library: library, now: now, calendar: calendar)
        let builder = SessionBuilderEngine.states(recovery: [:], weekly: heads)
            .mapValues { Int($0.weeklySets.rounded()) }
            .filter { $0.value > 0 }

        XCTAssertEqual(result, builder)
        XCTAssertGreaterThan(result[.triceps] ?? 0, 0)
        XCTAssertLessThan(result[.triceps] ?? 0, result[.chest] ?? 0)
    }

    func test_weeklySets_emptyWeek_isEmpty() {
        XCTAssertTrue(sets([], now: date(2026, 12, 9, hour: 12)).isEmpty)
        XCTAssertTrue(WeeklySetTargetEngine.rows(sets: [:], experience: .beginner).isEmpty)
    }

    // MARK: - Band status

    func test_rows_classifyAgainstBuilderBand_inAnatomicalOrder() {
        let rows = WeeklySetTargetEngine.rows(
            sets: [.calves: 25, .chest: 4, .biceps: 11],
            experience: .beginner
        )

        XCTAssertEqual(rows.map(\.target), [.chest, .biceps, .calves])
        XCTAssertEqual(rows.map(\.status), [.under, .inBand, .over])
        XCTAssertEqual(rows.first?.band, 10...12)
    }

    func test_rows_bandEdges_countAsInBand() {
        let rows = WeeklySetTargetEngine.rows(sets: [.chest: 12, .back: 16], experience: .intermediate)

        XCTAssertEqual(rows.map(\.status), [.inBand, .inBand])
    }

    func test_rows_underBandInSteepCut_areHeldNotUnder() {
        let rows = WeeklySetTargetEngine.rows(
            sets: [.chest: 4, .biceps: 11, .calves: 25],
            experience: .beginner,
            inCut: true
        )

        XCTAssertEqual(rows.map(\.status), [.held, .inBand, .over])
    }

    // MARK: - Helpers

    private func sets(_ sessions: [WorkoutSession], now: Date) -> [SessionBuilderEngine.Target: Int] {
        WeeklySetTargetEngine.weeklySets(from: sessions, library: library, now: now, calendar: calendar)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func session(at started: Date, exerciseID: String, workingSets: Int, warmupSets: Int = 0) -> WorkoutSession {
        var sets: [SetEntry] = []
        for _ in 0..<warmupSets {
            sets.append(SetEntry(index: sets.count + 1, weightKg: 10, reps: 10, completed: true, isWarmup: true))
        }
        for _ in 0..<workingSets {
            sets.append(SetEntry(index: sets.count + 1, weightKg: 20, reps: 8, completed: true))
        }
        return WorkoutSession(
            startedAt: started,
            finishedAt: started.addingTimeInterval(3600),
            exercises: [WorkoutExerciseEntry(exerciseID: exerciseID, index: 0, sets: sets)]
        )
    }
}
