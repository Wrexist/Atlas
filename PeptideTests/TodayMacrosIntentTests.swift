import XCTest
@testable import Peptide

/// Pins that Siri's calorie readout judges the target the way the
/// widgets do, with `CalorieBudget`'s band.
final class TodayMacrosIntentTests: XCTestCase {

    private func readout(calories: Int, target: Int) -> String {
        var resource = TodayMacrosIntent.readout(TodayMacrosIntent.MacrosReadout(
            calories: calories, calorieTarget: target, protein: 120, carbs: 200, fat: 60
        ))
        // The assertions read English words; pin it over the host's language.
        resource.locale = Locale(identifier: "en")
        return String(localized: resource)
    }

    func test_withinTheBand_saysOnTarget() {
        let spoken = readout(calories: 2_080, target: 2_000)
        XCTAssertTrue(spoken.contains("On target"), spoken)
        XCTAssertFalse(spoken.contains("over"), spoken)
    }

    func test_pastTheBand_saysHowFarOver() {
        let spoken = readout(calories: 2_300, target: 2_000)
        XCTAssertTrue(spoken.contains("300 over"), spoken)
    }

    func test_shortOfTheBand_saysWhatRemains() {
        let spoken = readout(calories: 1_500, target: 2_000)
        XCTAssertTrue(spoken.contains("500 remaining"), spoken)
    }

    func test_noTarget_saysTheTotalSoFar() {
        let spoken = readout(calories: 1_500, target: 0)
        XCTAssertTrue(spoken.contains("so far"), spoken)
    }
}
