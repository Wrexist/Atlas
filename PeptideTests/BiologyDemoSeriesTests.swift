import XCTest
@testable import Peptide

/// The screenshot demo shows demo nights on the Sleep card and Today's
/// rings; the biomarker cards and Biological Age must tell the same story.
@MainActor
final class BiologyDemoSeriesTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    /// 2025-10-09 08:00 in Stockholm.
    private let now = Date(timeIntervalSince1970: 1_759_989_600)

    func test_sleepSeries_lastFortnight_matchesSleepCardAndTodayDemo() throws {
        let series = try XCTUnwrap(BiologyDemoSeries.series(for: .sleepBaseline, days: 14, now: now, calendar: stockholm))

        XCTAssertEqual(series.count, 14)
        let averageHours = series.map(\.value).reduce(0, +) / Double(series.count)
        XCTAssertEqual(averageHours * 3600, SleepInsightsSection.demoInsights.averageAsleep, accuracy: 60)
        XCTAssertEqual(series.last?.value, HeroMetricSnapshot.demo.lastSleepHours)
        XCTAssertEqual(series.last?.date, stockholm.startOfDay(for: now))
    }

    func test_stepsSeries_today_isLeftOut() throws {
        let series = try XCTUnwrap(BiologyDemoSeries.series(for: .stepsBaseline, days: 14, now: now, calendar: stockholm))

        XCTAssertEqual(series.count, 13)
        XCTAssertLessThan(try XCTUnwrap(series.last?.date), stockholm.startOfDay(for: now))
    }

    func test_series_loggedBiomarkers_haveNoDemo() {
        for biomarker in [Biomarker.weight, .bodyFat, .waist, .bloodPressure, .bodyTemperature, .latestLabPanel] {
            XCTAssertNil(BiologyDemoSeries.series(for: biomarker, days: 14, now: now, calendar: stockholm))
        }
    }

    func test_dailySeries_demoProfile_unlocksAnEstimate() {
        let series = BiologyDemoSeries.dailySeries(
            days: BioAgeStateResolver.historyDays,
            vo2Days: BioAgeStateResolver.vo2HistoryDays,
            weightHistory: [],
            now: now,
            calendar: stockholm
        )
        let inputs = BiologicalAgeEngine.inputs(
            asOf: now,
            series: series,
            profile: .init(chronologicalAge: 30, sex: .male, bodyMassIndex: 24.2),
            calendar: stockholm
        )

        XCTAssertGreaterThanOrEqual(inputs.healthDataDays, BiologicalAgeEngine.windowDays)
        XCTAssertNotNil(BiologicalAgeEngine.estimate(inputs: inputs))
    }
}
