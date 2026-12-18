import XCTest
@testable import Peptide

final class DayReviewEngineTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    private var tomorrow: DayReviewEngine.Tomorrow {
        DayReviewEngine.Tomorrow(bedtime: "22:30", routineName: "Push A", isRestDay: false, boxName: "Chicken and rice")
    }

    private func day(_ score: Int, _ credits: [DayScoreEngine.Part: Double]) -> DayResult {
        DayResult(
            score: score,
            band: .forScore(score),
            credits: DayScoreEngine.Part.allCases.compactMap { part in
                credits[part].map { DayScoreEngine.PartCredit(part: part, credit: $0) }
            },
            closedAt: stockholm.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 21))
        )
    }

    // MARK: - Glow

    func test_glow_partEarnedThreeDaysRunning_namesThePattern() {
        let today = day(80, [.move: 1, .protein: 1, .logging: 0.5])
        let earlier = day(75, [.move: 0.4, .protein: 1, .logging: 1])

        let review = DayReviewEngine.review(today: today, previous: [earlier, earlier], wins: [], tomorrow: tomorrow)

        XCTAssertEqual(review.glow, "Protein held 3 days in a row.")
    }

    func test_glow_noPattern_namesTodaysStrongestPart() {
        let today = day(80, [.move: 1, .protein: 1, .logging: 0.5])

        let review = DayReviewEngine.review(today: today, previous: [nil, nil], wins: [], tomorrow: tomorrow)

        XCTAssertEqual(review.glow, "Movement went to plan today.")
    }

    func test_glow_lowDay_namesTheWinsInstead() {
        let today = day(45, [.move: 0, .protein: 0.9, .logging: 0.5])

        let review = DayReviewEngine.review(today: today, previous: [day(70, [.move: 1])], wins: ["Took a walk", "Logged your first meal"], tomorrow: tomorrow)

        XCTAssertEqual(review.glow, "Done anyway: Took a walk · Logged your first meal")
    }

    // MARK: - Grow

    func test_grow_weekOfHistory_picksLowestHitRateOverTodaysLowest() {
        // Today bedtime is lowest, but protein has missed its target all week.
        let today = day(70, [.move: 1, .protein: 0.7, .bedtime: 0.4])
        let earlier = day(70, [.move: 1, .protein: 0.5, .bedtime: 1])

        let review = DayReviewEngine.review(today: today, previous: [earlier, earlier, earlier], wins: [], tomorrow: tomorrow)

        XCTAssertEqual(review.growPart, .protein)
        XCTAssertEqual(review.nextStep, "When lunch comes tomorrow, eat Chicken and rice first.")
    }

    func test_grow_littleHistory_picksTodaysLowestPart() {
        let today = day(70, [.move: 1, .protein: 0.7, .bedtime: 0.4])

        let review = DayReviewEngine.review(today: today, previous: [nil], wins: [], tomorrow: tomorrow)

        XCTAssertEqual(review.growPart, .bedtime)
        XCTAssertEqual(review.nextStep, "When it's 22:30 tonight, put the phone away and go to bed.")
    }

    func test_grow_everyPartInFull_isOmitted() {
        let today = day(100, [.move: 1, .protein: 1])

        let review = DayReviewEngine.review(today: today, previous: [], wins: [], tomorrow: tomorrow)

        XCTAssertNil(review.grow)
        XCTAssertEqual(review.nextStep, "When it's 22:30 tonight, put the phone away and go to bed.")
    }

    func test_grow_moveOnARestDayTomorrow_suggestsAWalk() {
        var rest = tomorrow
        rest.isRestDay = true
        let today = day(60, [.move: 0.2, .protein: 1])

        let review = DayReviewEngine.review(today: today, previous: [nil], wins: [], tomorrow: rest)

        XCTAssertEqual(review.growPart, .move)
        XCTAssertEqual(review.nextStep, "When tomorrow's rest day starts, take a 10-minute walk.")
    }

    // MARK: - Self-compassion

    func test_compassion_secondLowDayInARow_replacesGrow() {
        let today = day(30, [.move: 0, .protein: 0.6])

        let review = DayReviewEngine.review(today: today, previous: [day(35, [.move: 0.5])], wins: [], tomorrow: tomorrow)

        XCTAssertNil(review.grow)
        XCTAssertEqual(review.compassion, DayReviewEngine.compassionLine)
    }

    func test_compassion_lowDayAfterAnUnclosedDay_replacesGrow() {
        let today = day(30, [.move: 0, .protein: 0.6])

        let review = DayReviewEngine.review(today: today, previous: [nil, day(80, [.move: 1])], wins: [], tomorrow: tomorrow)

        XCTAssertNotNil(review.compassion)
        XCTAssertNil(review.grow)
    }

    func test_compassion_firstClosedDayIsLow_keepsGrow() {
        let today = day(30, [.move: 0, .protein: 0.6])

        let review = DayReviewEngine.review(today: today, previous: [nil, nil, nil], wins: [], tomorrow: tomorrow)

        XCTAssertNil(review.compassion)
        XCTAssertNotNil(review.grow)
    }

    func test_compassion_lowDayAfterAGoodOne_keepsGrow() {
        let today = day(30, [.move: 0, .protein: 0.6])

        let review = DayReviewEngine.review(today: today, previous: [day(80, [.move: 1])], wins: [], tomorrow: tomorrow)

        XCTAssertNil(review.compassion)
        XCTAssertNotNil(review.grow)
    }

    // MARK: - Weekly plan

    func test_nextStep_weeklyPlanAndNothingToEase_quotesThePlan() {
        var picks = tomorrow
        picks.weeklyIfThen = "When I get home and put my bag down, I change into gym clothes."
        let today = day(95, [.move: 1, .protein: 1, .bedtime: 1])

        let review = DayReviewEngine.review(today: today, previous: [nil], wins: [], tomorrow: picks)

        XCTAssertNil(review.growPart)
        XCTAssertEqual(review.nextStep, "Your plan: When I get home and put my bag down, I change into gym clothes.")
    }

    func test_nextStep_weeklyPlanButAPartToEase_keepsThePartsStep() {
        var picks = tomorrow
        picks.weeklyIfThen = "When I get home and put my bag down, I change into gym clothes."
        let today = day(70, [.move: 1, .protein: 0.7, .bedtime: 0.4])

        let review = DayReviewEngine.review(today: today, previous: [nil], wins: [], tomorrow: picks)

        XCTAssertEqual(review.growPart, .bedtime)
        XCTAssertEqual(review.nextStep, "When it's 22:30 tonight, put the phone away and go to bed.")
    }

    func test_nextStep_weeklyPlanOnASecondHardDay_staysOffTheGoal() {
        var picks = tomorrow
        picks.weeklyIfThen = "When I get home and put my bag down, I change into gym clothes."
        let today = day(30, [.move: 0, .protein: 0.6])

        let review = DayReviewEngine.review(today: today, previous: [day(35, [.move: 0.5])], wins: [], tomorrow: picks)

        XCTAssertNotNil(review.compassion)
        XCTAssertEqual(review.nextStep, "When it's 22:30 tonight, put the phone away and go to bed.")
    }

    func test_nextStep_noWeeklyPlan_writesItsOwnIfThen() {
        let today = day(70, [.move: 1, .protein: 0.7, .bedtime: 0.4])

        let review = DayReviewEngine.review(today: today, previous: [nil], wins: [], tomorrow: tomorrow)

        XCTAssertEqual(review.nextStep, "When it's 22:30 tonight, put the phone away and go to bed.")
    }

    // MARK: - Copy

    func test_copy_everyLine_hasNoBannedWordsOrMarks() {
        let banned = ["missed", "failed", "streak", "!", "\u{2014}"]
        var lines = DayScoreEngine.Part.allCases.map { DayReviewEngine.growLine($0) }
        lines += DayScoreEngine.Band.allCases.map(\.title)
        lines += [DayReviewEngine.compassionLine, DayReviewEngine.hardDayLine(wins: []), DayReviewEngine.hardDayLine(wins: ["Took a walk"])]
        lines += [DayReviewEngine.weeklyStep(DayReviewEngine.Tomorrow(weeklyIfThen: "When I get home, I change clothes."))].compactMap { $0 }
        let parts: [DayScoreEngine.Part?] = DayScoreEngine.Part.allCases.map { Optional($0) } + [nil]
        for part in parts {
            for rest in [false, true] {
                for box in [nil, "Box"] as [String?] {
                    let plan = DayReviewEngine.Tomorrow(bedtime: "22:30", routineName: rest ? nil : "Push A", isRestDay: rest, boxName: box)
                    lines += [DayReviewEngine.nextStep(for: part, tomorrow: plan)].compactMap { $0 }
                }
            }
        }
        for line in lines {
            for word in banned {
                XCTAssertFalse(line.lowercased().contains(word), "\"\(line)\" contains \(word)")
            }
            XCTAssertFalse(line.unicodeScalars.contains { $0.properties.isEmojiPresentation }, "\"\(line)\" has an emoji")
        }
    }
}
