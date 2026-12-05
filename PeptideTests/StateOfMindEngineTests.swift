import XCTest
@testable import Peptide

final class StateOfMindEngineTests: XCTestCase {

    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// 2025-10-09 00:00 UTC.
    private let midnight = Date(timeIntervalSince1970: 1_759_968_000)

    private func at(day offset: Int, hour: Int) -> Date {
        midnight.addingTimeInterval(Double(offset) * 86_400 + Double(hour) * 3600)
    }

    private func mood(_ kind: HealthMood.Kind, _ valence: Double, day: Int = 0, hour: Int = 12, labels: [String] = []) -> HealthMood {
        HealthMood(date: at(day: day, hour: hour), kind: kind, valence: valence, labels: labels)
    }

    // MARK: - Valence

    func test_valence_atEachBoundary_landsOnTheNamedStep() {
        XCTAssertEqual(StateOfMindEngine.mood(valence: -1), .awful)
        XCTAssertEqual(StateOfMindEngine.mood(valence: -0.6), .awful)
        XCTAssertEqual(StateOfMindEngine.mood(valence: -0.59), .low)
        XCTAssertEqual(StateOfMindEngine.mood(valence: -0.2), .low)
        XCTAssertEqual(StateOfMindEngine.mood(valence: -0.19), .okay)
        XCTAssertEqual(StateOfMindEngine.mood(valence: 0.19), .okay)
        XCTAssertEqual(StateOfMindEngine.mood(valence: 0.2), .good)
        XCTAssertEqual(StateOfMindEngine.mood(valence: 0.59), .good)
        XCTAssertEqual(StateOfMindEngine.mood(valence: 0.6), .great)
        XCTAssertEqual(StateOfMindEngine.mood(valence: 1), .great)
    }

    // MARK: - Per day

    func test_dailyAndMomentarySameDay_dailyMoodWins() {
        let days = StateOfMindEngine.healthFilledDays(atlas: [], health: [
            mood(.momentary, -0.9, hour: 9, labels: ["Stressed"]),
            mood(.daily, 0.7, hour: 21, labels: ["Grateful"]),
            mood(.momentary, -0.8, hour: 22),
        ], calendar: utc)

        XCTAssertEqual(days, [.init(date: midnight, mood: .great, labels: ["Grateful"], source: .health)])
    }

    func test_onlyMomentary_valencesAveragedAndLabelsMergedOnce() {
        let days = StateOfMindEngine.healthFilledDays(atlas: [], health: [
            mood(.momentary, -0.6, hour: 18, labels: ["Drained", "Stressed"]),
            mood(.momentary, 0, hour: 9, labels: ["Stressed"]),
        ], calendar: utc)

        // Mean −0.3; either alone would read awful or okay.
        XCTAssertEqual(days, [.init(date: midnight, mood: .low, labels: ["Stressed", "Drained"], source: .health)])
    }

    func test_atlasEntryOnTheSameDay_atlasMoodWins() {
        let atlas = [HealthJournalEntry(day: midnight, mood: .good, note: "Long walk", calendar: utc)]
        let health = [mood(.daily, -0.9), mood(.daily, 0.3, day: -1, labels: ["Calm"])]

        let days = StateOfMindEngine.days(atlas: atlas, health: health, calendar: utc)

        XCTAssertEqual(days[midnight], .init(date: midnight, mood: .good, labels: [], source: .atlas))
        XCTAssertEqual(days[at(day: -1, hour: 0)], .init(date: at(day: -1, hour: 0), mood: .good, labels: ["Calm"], source: .health))
        XCTAssertEqual(StateOfMindEngine.healthFilledDays(atlas: atlas, health: health, calendar: utc).map(\.date), [at(day: -1, hour: 0)])
    }

    func test_noMoods_isEmpty() {
        XCTAssertTrue(StateOfMindEngine.days(atlas: [], health: [], calendar: utc).isEmpty)
        XCTAssertTrue(StateOfMindEngine.healthFilledDays(atlas: [], health: [], calendar: utc).isEmpty)
    }
}
