import XCTest
@testable import Peptide

final class WaterUndoStackTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    private func date(day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    func test_popLatest_afterThreeTaps_takesThemBackNewestFirst() {
        var stack = WaterUndoStack()
        stack.push(WaterGlassLog(fluidOunces: 8, date: date(day: 29, hour: 9)))
        stack.push(WaterGlassLog(fluidOunces: 16, date: date(day: 29, hour: 10)))
        stack.push(WaterGlassLog(fluidOunces: 32, date: date(day: 29, hour: 11)))
        let today = date(day: 29, hour: 12)

        var amounts: [Double] = []
        while let log = stack.popLatest(on: today, dayTotal: 100, calendar: calendar) {
            amounts.append(log.fluidOunces)
        }

        XCTAssertEqual(amounts, [32, 16, 8])
        XCTAssertFalse(stack.canUndo(on: today, dayTotal: 100, calendar: calendar))
    }

    func test_popLatest_keepsTheLogDateSoTheRightDayIsLowered() {
        var stack = WaterUndoStack()
        let logged = date(day: 29, hour: 9)
        stack.push(WaterGlassLog(fluidOunces: 8, date: logged))

        let removal = stack.popLatest(on: date(day: 29, hour: 22), dayTotal: 8, calendar: calendar)

        XCTAssertEqual(removal?.date, logged)
    }

    func test_popLatest_skipsAddsLoggedOnAnotherDay() {
        var stack = WaterUndoStack()
        stack.push(WaterGlassLog(fluidOunces: 8, date: date(day: 28, hour: 9)))
        stack.push(WaterGlassLog(fluidOunces: 16, date: date(day: 29, hour: 9)))

        let yesterday = stack.popLatest(on: date(day: 28, hour: 20), dayTotal: 50, calendar: calendar)

        XCTAssertEqual(yesterday?.fluidOunces, 8)
        XCTAssertTrue(stack.canUndo(on: date(day: 29, hour: 20), dayTotal: 50, calendar: calendar))
    }

    func test_canUndo_whenTheDayWasEmptiedElsewhere_isFalse() {
        var stack = WaterUndoStack()
        let today = date(day: 29, hour: 9)
        stack.push(WaterGlassLog(fluidOunces: 8, date: today))

        XCTAssertFalse(stack.canUndo(on: today, dayTotal: 0, calendar: calendar))
    }

    func test_latest_namesTheAddThatPopLatestTakesNext() {
        var stack = WaterUndoStack()
        let today = date(day: 29, hour: 9)
        stack.push(WaterGlassLog(fluidOunces: 8, date: today))
        stack.push(WaterGlassLog(fluidOunces: 16, date: today))

        let next = stack.latest(on: today, dayTotal: 50, calendar: calendar)

        XCTAssertEqual(next?.fluidOunces, 16)
        XCTAssertEqual(stack.popLatest(on: today, dayTotal: 50, calendar: calendar)?.fluidOunces, next?.fluidOunces)
    }

    func test_popLatest_neverTakesMoreThanTheDayHolds() {
        var stack = WaterUndoStack()
        stack.push(WaterGlassLog(fluidOunces: 32, date: date(day: 29, hour: 9)))

        let removal = stack.popLatest(on: date(day: 29, hour: 10), dayTotal: 10, calendar: calendar)

        XCTAssertEqual(removal?.fluidOunces, 10)
    }

    func test_nextRemoval_withNothingStacked_takesOneGlass() {
        var stack = WaterUndoStack()
        let now = date(day: 29, hour: 15)

        let removal = stack.nextRemoval(on: now, dayTotal: 40, glass: 8, fallbackDate: now, calendar: calendar)

        XCTAssertEqual(removal?.fluidOunces, 8)
        XCTAssertEqual(removal?.date, now)
    }

    func test_nextRemoval_onAnEmptyDay_removesNothing() {
        var stack = WaterUndoStack()
        stack.push(WaterGlassLog(fluidOunces: 8, date: date(day: 29, hour: 9)))
        let now = date(day: 29, hour: 15)

        XCTAssertNil(stack.nextRemoval(on: now, dayTotal: 0, glass: 8, fallbackDate: now, calendar: calendar))
    }

    func test_push_pastCapacity_dropsTheOldestAdds() {
        var stack = WaterUndoStack()
        for hour in 0..<(WaterUndoStack.capacity + 3) {
            stack.push(WaterGlassLog(fluidOunces: Double(hour + 1), date: date(day: 29, hour: 0)))
        }

        XCTAssertEqual(stack.logs.count, WaterUndoStack.capacity)
        XCTAssertEqual(stack.logs.first?.fluidOunces, 4)
    }
}

final class WaterFillEngineTests: XCTestCase {
    func test_surfaceY_emptyDay_sitsAtTheSoles() {
        XCTAssertEqual(WaterFillEngine.surfaceY(progress: 0), WaterFillEngine.solesY)
        XCTAssertEqual(WaterFillEngine.surfaceY(progress: -1), WaterFillEngine.solesY)
        XCTAssertEqual(WaterFillEngine.surfaceY(progress: .nan), WaterFillEngine.solesY)
    }

    func test_surfaceY_pastTheGoal_staysAtTheCrown() {
        XCTAssertEqual(WaterFillEngine.surfaceY(progress: 1), WaterFillEngine.crownY, accuracy: 1e-9)
        XCTAssertEqual(WaterFillEngine.surfaceY(progress: 1.6), WaterFillEngine.crownY, accuracy: 1e-9)
    }

    func test_surfaceY_halfway_isMidBody() {
        let mid = (WaterFillEngine.solesY + WaterFillEngine.crownY) / 2
        XCTAssertEqual(WaterFillEngine.surfaceY(progress: 0.5), mid, accuracy: 1e-9)
    }

    func test_sloshAmplitude_peaksAtTheLogAndSettlesFlat() {
        XCTAssertEqual(WaterFillEngine.sloshAmplitude(elapsed: 0), WaterFillEngine.peakAmplitude)
        XCTAssertLessThan(WaterFillEngine.sloshAmplitude(elapsed: 1), WaterFillEngine.peakAmplitude)
        XCTAssertEqual(WaterFillEngine.sloshAmplitude(elapsed: WaterFillEngine.sloshDuration), 0)
        XCTAssertEqual(WaterFillEngine.sloshAmplitude(elapsed: -0.1), 0)
    }
}
