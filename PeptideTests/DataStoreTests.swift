import SwiftData
import XCTest
@testable import Peptide

@MainActor
final class DataStoreTests: XCTestCase {

    private var store: AppDataStore!

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: HealthSyncSettings.connectedKey)
        SwiftDataRepository.shared.configureForTesting()
        store = DataStore(seedSampleData: true)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: HealthSyncSettings.connectedKey)
        SwiftDataRepository.shared.deleteAll()
        store = nil
        super.tearDown()
    }

    // MARK: - Protocol Management

    func test_statusLists_twoActiveOnePausedOneCompleted_splitByStatus() {
        let active = [fixtureProtocol(.active), fixtureProtocol(.active)]
        let paused = fixtureProtocol(.paused)
        let completed = fixtureProtocol(.completed)
        store.protocols = [active[0], paused, completed, active[1]]

        XCTAssertEqual(store.activeProtocols.map(\.id), active.map(\.id))
        XCTAssertEqual(store.pausedProtocols.map(\.id), [paused.id])
        XCTAssertEqual(store.completedProtocols.map(\.id), [completed.id])
    }

    func test_addProtocol_insertsAtBeginning() {
        let initialCount = store.protocols.count
        let newProtocol = PeptideProtocol(
            id: UUID(),
            name: "Test Protocol",
            peptides: [],
            schedule: ProtocolSchedule(daysOfWeek: [1, 3, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 4,
            startDate: Date(),
            status: .active,
            notes: ""
        )
        store.addProtocol(newProtocol)
        XCTAssertEqual(store.protocols.count, initialCount + 1)
        XCTAssertEqual(store.protocols.first?.id, newProtocol.id)
    }

    func test_deleteProtocol_removesProtocolAndEntries() {
        guard let proto = store.protocols.first else {
            XCTFail("No protocols in store")
            return
        }
        let protocolId = proto.id
        store.deleteProtocol(id: protocolId)
        XCTAssertFalse(store.protocols.contains { $0.id == protocolId })
        XCTAssertFalse(store.entries.contains { $0.protocolId == protocolId })
    }

    func test_deleteProtocol_removesItsJournalNotesOnly() {
        guard let proto = store.protocols.first else {
            XCTFail("No protocols in store")
            return
        }
        let otherID = UUID()
        store.saveProtocolNote(ProtocolNote(protocolID: proto.id, body: "Felt flat"))
        store.saveProtocolNote(ProtocolNote(protocolID: otherID, body: "Keep"))

        store.deleteProtocol(id: proto.id)

        XCTAssertTrue(store.protocolNotes(for: proto.id).isEmpty)
        XCTAssertEqual(store.protocolNotes(for: otherID).map(\.body), ["Keep"])
    }

    func test_updateProtocolStatus_changesStatus() {
        guard let proto = store.protocols.first(where: { $0.status == .active }) else {
            XCTFail("No active protocols")
            return
        }
        store.updateProtocolStatus(id: proto.id, to: .paused)
        let updated = store.protocols.first { $0.id == proto.id }
        XCTAssertEqual(updated?.status, .paused)
    }

    func test_pauseThenResume_recordsThePause() {
        guard let proto = store.protocols.first(where: { $0.status == .active }) else {
            XCTFail("No active protocols")
            return
        }
        store.updateProtocolStatus(id: proto.id, to: .paused)
        XCTAssertNotNil(store.protocols.first { $0.id == proto.id }?.pausedSince)

        store.updateProtocolStatus(id: proto.id, to: .active)
        let resumed = store.protocols.first { $0.id == proto.id }
        XCTAssertNil(resumed?.pausedSince)
        XCTAssertEqual(resumed?.pausedIntervals.count, 1)
    }

    func test_resume_todaysSlotThatFellInThePause_isNotBroughtBackAsMissed() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Midnight",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["12:00 AM"]),
            cycleLengthWeeks: 4,
            startDate: calendar.date(byAdding: .day, value: -3, to: today)!,
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)
        store.updateProtocolStatus(id: proto.id, to: .paused)
        // The pause began before today's 00:00 slot, so that dose was never due.
        let index = store.protocols.firstIndex { $0.id == proto.id }!
        store.protocols[index].pausedSince = calendar.date(byAdding: .day, value: -1, to: today)!

        store.updateProtocolStatus(id: proto.id, to: .active)

        XCTAssertFalse(store.entries.contains {
            $0.protocolId == proto.id && calendar.isDateInToday($0.date) && !$0.isLogged
        })
    }

    func test_movePeptideAfterTodaysDose_destinationDoesNotShowItDueAgain() {
        let schedule = ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["8:00 AM"])
        let source = PeptideProtocol(
            id: UUID(), name: "Source", peptides: [MockPeptides.bpc157], schedule: schedule,
            cycleLengthWeeks: 4, startDate: Calendar.current.startOfDay(for: Date()), status: .active, notes: ""
        )
        let destination = PeptideProtocol(
            id: UUID(), name: "Destination", peptides: [], schedule: schedule,
            cycleLengthWeeks: 4, startDate: Calendar.current.startOfDay(for: Date()), status: .active, notes: ""
        )
        store.addProtocol(source)
        store.addProtocol(destination)
        guard let taken = store.entries.first(where: {
            $0.protocolId == source.id && Calendar.current.isDateInToday($0.date)
        }) else {
            XCTFail("No dose today")
            return
        }
        store.logDose(entryId: taken.id, actualDose: nil, actualTime: nil, injectionSite: nil, notes: "")

        XCTAssertTrue(store.addPeptide(MockPeptides.bpc157, toProtocolId: destination.id))

        XCTAssertFalse(store.entries.contains {
            $0.protocolId == destination.id && Calendar.current.isDateInToday($0.date)
        }, "The dose taken under the source must not come back as due")
    }

    func test_spinOffAfterTodaysDose_nextActivationDoesNotShowItDueAgain() {
        let schedule = ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["8:00 AM"])
        let start = Calendar.current.startOfDay(for: Date())
        let source = PeptideProtocol(
            id: UUID(), name: "Source", peptides: [MockPeptides.bpc157], schedule: schedule,
            cycleLengthWeeks: 4, startDate: start, status: .active, notes: ""
        )
        store.addProtocol(source)
        guard let taken = store.entries.first(where: {
            $0.protocolId == source.id && Calendar.current.isDateInToday($0.date)
        }) else {
            XCTFail("No dose today")
            return
        }
        store.logDose(entryId: taken.id, actualDose: nil, actualTime: nil, injectionSite: nil, notes: "")
        let spunOff = PeptideProtocol(
            id: UUID(), name: "Solo", peptides: [MockPeptides.bpc157], schedule: schedule,
            cycleLengthWeeks: 4, startDate: start, status: .active, notes: ""
        )
        store.addProtocol(spunOff)

        store.handleAppActivation()

        XCTAssertFalse(store.entries.contains {
            $0.protocolId == spunOff.id && Calendar.current.isDateInToday($0.date) && !$0.isLogged
        }, "The dose taken under the source must not come back as due on the next open")
    }

    func test_setPeptideSchedule_doseWithoutCustomSchedule_reachesTodaysDoses() {
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Dose",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 4,
            startDate: Calendar.current.startOfDay(for: Date()),
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)

        store.setPeptideSchedule(protocolId: proto.id, peptideId: MockPeptides.bpc157.id, schedule: nil, dose: " 300 mcg ")

        let updated = store.protocols.first { $0.id == proto.id }
        XCTAssertEqual(updated?.peptideSchedules.isEmpty, true, "A dose alone must not fork the schedule")
        XCTAssertEqual(updated?.dose(for: MockPeptides.bpc157.id), "300 mcg")
        let today = store.entries.filter { $0.protocolId == proto.id && Calendar.current.isDateInToday($0.date) }
        XCTAssertFalse(today.isEmpty)
        XCTAssertTrue(today.allSatisfy { $0.dose == "300 mcg" })
    }

    func test_materializeEntry_pastDayTheAppWasNotOpened_createsTheSlotOnce() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Backfill",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 4,
            startDate: calendar.date(byAdding: .day, value: -5, to: today)!,
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)
        let day = calendar.date(byAdding: .day, value: -3, to: today)!

        let entry = store.materializeEntry(protocolId: proto.id, peptideId: MockPeptides.bpc157.id, day: day, time: "8:00 AM")
        let again = store.materializeEntry(protocolId: proto.id, peptideId: MockPeptides.bpc157.id, day: day, time: "8:00 AM")

        XCTAssertEqual(entry?.date, calendar.date(bySettingHour: 8, minute: 0, second: 0, of: day))
        XCTAssertEqual(entry?.completed, false)
        XCTAssertEqual(again?.id, entry?.id)
        XCTAssertEqual(store.entries.filter { $0.protocolId == proto.id && calendar.isDate($0.date, inSameDayAs: day) }.count, 1)
    }

    func test_materializeEntry_futureDay_createsNothing() {
        let calendar = Calendar.current
        guard let proto = store.protocols.first(where: { $0.status == .active }),
              let peptide = proto.peptides.first else {
            XCTFail("No active protocol with peptides")
            return
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!

        XCTAssertNil(store.materializeEntry(protocolId: proto.id, peptideId: peptide.id, day: tomorrow, time: "8:00 AM"))
    }

    func test_updateProtocol_startMovedLater_dropsDosesThatWereNeverDue() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Moved",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 4,
            startDate: calendar.date(byAdding: .day, value: -3, to: today)!,
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)
        store.entries.append(fixtureEntry(proto, daysAgo: 2, completed: false))
        let newStart = calendar.date(byAdding: .day, value: 7, to: today)!

        store.updateProtocol(
            id: proto.id, name: proto.name, peptides: proto.peptides, schedule: proto.schedule,
            cycleLengthWeeks: proto.cycleLengthWeeks, startDate: newStart, notes: proto.notes
        )

        XCTAssertEqual(store.protocols.first { $0.id == proto.id }?.startDate, newStart)
        XCTAssertFalse(store.entries.contains { $0.protocolId == proto.id && !$0.isLogged })
    }

    func test_restartProtocol_completedCycle_resetsStartDateAndActivates() {
        for other in store.protocols {
            store.updateProtocolStatus(id: other.id, to: .paused)
        }
        let finished = PeptideProtocol(
            id: UUID(),
            name: "Finished Protocol",
            peptides: [],
            schedule: ProtocolSchedule(daysOfWeek: [1, 3, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 4,
            startDate: Calendar.current.date(byAdding: .weekOfYear, value: -12, to: Date())!,
            status: .completed,
            notes: ""
        )
        store.addProtocol(finished)

        XCTAssertTrue(store.restartProtocol(id: finished.id))
        let updated = store.protocols.first { $0.id == finished.id }
        XCTAssertEqual(updated?.status, .active)
        XCTAssertEqual(updated?.startDate, Calendar.current.startOfDay(for: Date()))
    }

    func test_restartProtocol_everyThreeDaysOffCadence_dosesStartToday() {
        for other in store.protocols {
            store.updateProtocolStatus(id: other.id, to: .paused)
        }
        let today = Calendar.current.startOfDay(for: Date())
        let finished = PeptideProtocol(
            id: UUID(),
            name: "Every three days",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(
                daysOfWeek: [], timesPerDay: 1, preferredTimes: ["12:00 AM"],
                intervalDays: 3, intervalAnchor: Calendar.current.date(byAdding: .day, value: -4, to: today)!
            ),
            cycleLengthWeeks: 4,
            startDate: Calendar.current.date(byAdding: .day, value: -4, to: today)!,
            status: .completed,
            notes: ""
        )
        store.addProtocol(finished)

        XCTAssertTrue(store.restartProtocol(id: finished.id))

        XCTAssertTrue(store.entries.contains {
            $0.protocolId == finished.id && Calendar.current.isDateInToday($0.date)
        })
    }

    func test_restartProtocol_completedEarlierToday_bringsBackTheRestOfTheDay() {
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Twice daily",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 2, preferredTimes: ["12:00 AM", "11:59 PM"]),
            cycleLengthWeeks: 4,
            startDate: Calendar.current.date(byAdding: .day, value: -3, to: Date())!,
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)
        let todays = { self.store.entries.filter { $0.protocolId == proto.id && Calendar.current.isDateInToday($0.date) } }
        guard let first = todays().min(by: { $0.date < $1.date }) else {
            XCTFail("No dose today")
            return
        }
        store.logDose(entryId: first.id, actualDose: nil, actualTime: nil, injectionSite: nil, notes: "")
        store.updateProtocolStatus(id: proto.id, to: .completed)

        XCTAssertTrue(store.restartProtocol(id: proto.id))

        XCTAssertEqual(todays().count, 2)
        XCTAssertEqual(todays().filter(\.completed).map(\.id), [first.id])
    }

    func test_restartProtocol_activeProtocolAtFreeCap_restartsCycle() throws {
        StoreService.paywallEnabled = true
        defer { StoreService.paywallEnabled = false }
        try XCTSkipIf(StoreService.shared.isProUser, "Free-tier cap only applies without Pro")
        let protos = (0..<4).map { index in
            PeptideProtocol(
                id: UUID(),
                name: "Active \(index)",
                peptides: [],
                schedule: ProtocolSchedule(daysOfWeek: [1, 3, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
                cycleLengthWeeks: 4,
                startDate: Calendar.current.date(byAdding: .weekOfYear, value: -5, to: Date())!,
                status: .active,
                notes: ""
            )
        }
        protos.forEach(store.addProtocol)
        let ended = protos[0]

        XCTAssertTrue(store.restartProtocol(id: ended.id),
                      "Restarting an already-active protocol doesn't raise the active count")
        let updated = store.protocols.first { $0.id == ended.id }
        XCTAssertEqual(updated?.startDate, Calendar.current.startOfDay(for: Date()))
    }

    func test_totalHabitCompletions_partialAndDuplicateDays_countOnlyFinishedDays() {
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 8)
        let now = Date()
        let earlier = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        store.profile.habits = [water]
        store.profile.habitEntries = [
            HabitEntry(habitId: water.id, date: now, value: 1),
            HabitEntry(habitId: water.id, date: earlier, value: 8),
            HabitEntry(habitId: water.id, date: earlier, value: 8),
        ]

        XCTAssertEqual(store.totalHabitCompletions, 1)
    }

    // MARK: - Entry Management

    func test_toggleEntry_flipsCompletionState() {
        guard let entry = store.entries.first else {
            XCTFail("No entries in store")
            return
        }
        let wasCompleted = entry.completed
        store.toggleEntry(entry.id)
        let updated = store.entries.first { $0.id == entry.id }
        XCTAssertEqual(updated?.completed, !wasCompleted)
    }

    func test_todayEntries_onlyContainsTodaysActiveEntries() {
        let calendar = Calendar.current
        let activeIds = Set(store.activeProtocols.map(\.id))
        for entry in store.todayEntries {
            XCTAssertTrue(calendar.isDateInToday(entry.date))
            XCTAssertTrue(activeIds.contains(entry.protocolId))
        }
    }

    func test_addProtocol_duringWashout_generatesNoEntriesToday() {
        let start = Calendar.current.date(
            byAdding: .day,
            value: -8,
            to: Calendar.current.startOfDay(for: Date())
        ) ?? Date()
        let proto = PeptideProtocol(
            id: UUID(),
            name: "One on, one off",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5, 6, 7], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 1,
            washoutWeeks: 1,
            startDate: start,
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)
        XCTAssertFalse(store.entries.contains { $0.protocolId == proto.id })
    }

    func test_addPeptide_toForkedProtocol_keepsAttributionAndCreationDate() {
        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let templateID = UUID()
        let forked = PeptideProtocol(
            id: UUID(),
            name: "From template",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 3, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: Date(),
            status: .paused,
            notes: "",
            authorName: "Winday Editorial",
            authorHandle: "@atlas",
            forkedFromStackId: templateID,
            createdAt: createdAt
        )
        store.addProtocol(forked)

        store.addPeptide(MockPeptides.tb500, toProtocolId: forked.id)

        let updated = store.protocols.first { $0.id == forked.id }
        XCTAssertEqual(updated?.peptides.count, 2)
        XCTAssertEqual(updated?.forkedFromStackId, templateID)
        XCTAssertEqual(updated?.authorName, "Winday Editorial")
        XCTAssertEqual(updated?.authorHandle, "@atlas")
        XCTAssertEqual(updated?.createdAt, createdAt)
    }

    func test_addPeptide_withMovedPeptidesSchedule_keepsItsCustomDose() {
        let destination = PeptideProtocol(
            id: UUID(),
            name: "Destination",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 3, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: Date(),
            status: .paused,
            notes: ""
        )
        store.addProtocol(destination)
        let moved = ProtocolSchedule(
            daysOfWeek: [2, 4],
            timesPerDay: 1,
            preferredTimes: ["9:00 PM"],
            customDose: "250 mcg"
        )

        store.addPeptide(MockPeptides.tb500, toProtocolId: destination.id, schedule: moved)

        let updated = store.protocols.first { $0.id == destination.id }
        XCTAssertEqual(updated?.schedule(for: MockPeptides.tb500.id), moved)
    }

    func test_addPeptides_withAlreadyPresentPeptide_addsOnlyNewOnesAndReturnsCount() {
        let target = PeptideProtocol(
            id: UUID(),
            name: "Target",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 3, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: Date(),
            status: .paused,
            notes: ""
        )
        store.addProtocol(target)

        let added = store.addPeptides(
            [MockPeptides.bpc157, MockPeptides.tb500, MockPeptides.semax],
            toProtocolId: target.id
        )

        let updated = store.protocols.first { $0.id == target.id }
        XCTAssertEqual(added, 2)
        XCTAssertEqual(
            updated?.peptides.map(\.id),
            [MockPeptides.bpc157.id, MockPeptides.tb500.id, MockPeptides.semax.id]
        )
    }

    func test_todayEntries_areSortedByDate() {
        let today = store.todayEntries
        for (earlier, later) in zip(today, today.dropFirst()) {
            XCTAssertLessThanOrEqual(earlier.date, later.date)
        }
    }

    func test_entriesFor_respectsDaysCutoff() {
        guard let proto = store.protocols.first else { return XCTFail("Seed data should include a protocol") }
        let entries7 = store.entriesFor(protocolId: proto.id, days: 7)
        let entries30 = store.entriesFor(protocolId: proto.id, days: 30)
        XCTAssertLessThanOrEqual(entries7.count, entries30.count)
    }

    func test_entriesFor_sortedByDateDescending() {
        guard let proto = store.protocols.first else { return XCTFail("Seed data should include a protocol") }
        let entries = store.entriesFor(protocolId: proto.id, days: 30)
        for (newer, older) in zip(entries, entries.dropFirst()) {
            XCTAssertGreaterThanOrEqual(newer.date, older.date)
        }
    }

    // MARK: - Stats

    func test_totalDoses_twoCompletedOnePending_isTwo() {
        let proto = fixtureProtocol(.active)
        store.protocols = [proto]
        store.entries = [
            fixtureEntry(proto, daysAgo: 0, completed: true),
            fixtureEntry(proto, daysAgo: 1, completed: false),
            fixtureEntry(proto, daysAgo: 2, completed: true),
        ]

        XCTAssertEqual(store.totalDoses, 2)
    }

    func test_doseDaysLogged_countsUniqueDays() {
        let calendar = Calendar.current
        let uniqueDays = Set(store.entries.filter(\.completed).map { calendar.startOfDay(for: $0.date) })
        XCTAssertEqual(store.doseDaysLogged, uniqueDays.count)
    }

    /// Logged today and the two days before, missed day 3, and an older
    /// five-day run (days 4–8). A paused protocol's dose on the missed day
    /// must not rescue it.
    func test_streaks_knownDosingHistory_matchExactCounts() {
        let active = fixtureProtocol(.active)
        let paused = fixtureProtocol(.paused)
        store.protocols = [active, paused]
        store.profile.streakFreezeDays = []
        store.entries = (0...8).map { fixtureEntry(active, daysAgo: $0, completed: $0 != 3) }
            + [fixtureEntry(paused, daysAgo: 3, completed: true)]

        XCTAssertEqual(store.currentStreak, 3)
        XCTAssertEqual(store.bestStreak, 5)
    }

    // MARK: - Adaptive target notice

    private func kcalTargets(_ kcal: Int) -> NutritionTargets {
        NutritionTargets(calories: kcal, proteinG: 150, carbsG: 200, fatG: 70, fiberG: 30)
    }

    private func applyAutomaticChange(from previous: Int, to next: Int) {
        store.updateNutritionTargets(kcalTargets(next), adaptive: AdaptiveTargetsSetting(
            isEnabled: true,
            followedTargets: kcalTargets(next),
            lastAutomaticChange: AdaptiveTargetChange(previous: kcalTargets(previous), date: Date())
        ))
    }

    func test_undoAdaptiveTargetChange_targetsStillFollowed_restoresPrevious() {
        applyAutomaticChange(from: 2_000, to: 2_200)

        store.undoAdaptiveTargetChange()

        XCTAssertEqual(store.profile.nutritionTargets, kcalTargets(2_000))
        XCTAssertNil(store.unacknowledgedAdaptiveTargetChange)
    }

    func test_undoAdaptiveTargetChange_targetsReplacedSince_keepsNewTargets() {
        applyAutomaticChange(from: 2_000, to: 2_200)
        store.updateNutritionTargets(kcalTargets(1_800))

        XCTAssertNil(store.unacknowledgedAdaptiveTargetChange,
                     "The note must not name a target that is no longer saved")
        store.undoAdaptiveTargetChange()

        XCTAssertEqual(store.profile.nutritionTargets, kcalTargets(1_800),
                       "Undo must not overwrite targets set after the automatic change")
    }

    func test_targetsFollowEstimate_switchOnWithCustomTargets_isFalse() {
        store.updateNutritionTargets(kcalTargets(1_800), adaptive: AdaptiveTargetsSetting(isEnabled: true, followedTargets: nil))

        XCTAssertFalse(store.targetsFollowEstimate)
    }

    func test_targetsFollowEstimate_switchOnWithFollowedTargets_isTrue() {
        applyAutomaticChange(from: 2_000, to: 2_200)

        XCTAssertTrue(store.targetsFollowEstimate)
    }

    // MARK: - Profile

    func test_updateGoals_setsGoalsSorted() {
        store.updateGoals(Set(["Muscle Recovery", "Better Sleep", "Fat Loss"]))
        XCTAssertEqual(store.profile.goals, ["Better Sleep", "Fat Loss", "Muscle Recovery"])
    }

    func test_toggleHealthConnection_disconnectsWithoutNeedingHealthKit() async {
        // Only the disconnect direction is deterministic. Connecting awaits a
        // real HealthKit authorization that a unit test cannot obtain, so the
        // service returns false and deliberately leaves the flag alone — the
        // old version of this test called an `async` method synchronously and
        // asserted a flip that would not happen in either direction.
        store.profile.healthConnected = true

        let didToggle = await store.toggleHealthConnection()

        XCTAssertTrue(didToggle)
        XCTAssertFalse(store.profile.healthConnected)
    }

    // MARK: - Profile customization

    func test_profileSyncedAsHealthConnected_onADeviceThatNeverConnected_isNotConnected() {
        var synced = MockProfile.current
        synced.healthConnected = true
        SwiftDataRepository.shared.saveProfile(synced)
        UserDefaults.standard.removeObject(forKey: HealthSyncSettings.connectedKey)

        let otherDevice = DataStore()

        XCTAssertFalse(otherDevice.profile.healthConnected)
    }

    func test_profileSyncedAsDisconnected_onADeviceThatConnected_staysConnected() {
        SwiftDataRepository.shared.saveProfile(MockProfile.current)
        HealthSyncSettings.setConnected(true)

        let connectedDevice = DataStore()

        XCTAssertTrue(connectedDevice.profile.healthConnected)
    }

    func test_updateProfileIdentity_trimsWhitespaceAndPersists() {
        store.updateProfileIdentity(name: "  Casey  ", bio: "\n Optimizing recovery.\n ")
        XCTAssertEqual(store.profile.name, "Casey")
        XCTAssertEqual(store.profile.bio, "Optimizing recovery.")
    }

    func test_updateAvatarImageData_setsAndClears() {
        let payload = Data([0x01, 0x02, 0x03, 0x04])
        store.updateAvatarImageData(payload)
        XCTAssertEqual(store.profile.avatarImageData, payload)

        store.updateAvatarImageData(nil)
        XCTAssertNil(store.profile.avatarImageData)
    }

    func test_setPrimaryGoal_acceptsExistingGoal() {
        store.updateGoals(["Better Sleep", "Muscle Recovery"])
        store.setPrimaryGoal("Better Sleep")
        XCTAssertEqual(store.profile.primaryGoal, "Better Sleep")
    }

    func test_setPrimaryGoal_ignoresUnknownGoal() {
        store.updateGoals(["Better Sleep"])
        store.setPrimaryGoal("Better Sleep")
        // Unknown goals are silently ignored — the existing pin must stay.
        store.setPrimaryGoal("Cognitive Edge")
        XCTAssertEqual(store.profile.primaryGoal, "Better Sleep")
    }

    func test_setPrimaryGoal_nilClearsPin() {
        store.updateGoals(["Better Sleep"])
        store.setPrimaryGoal("Better Sleep")
        store.setPrimaryGoal(nil)
        XCTAssertNil(store.profile.primaryGoal)
    }

    func test_updateGoals_dropsStalePrimaryGoalWhenRemoved() {
        store.updateGoals(["Better Sleep", "Muscle Recovery"])
        store.setPrimaryGoal("Better Sleep")

        // The user un-checks the pinned goal — the pin must be dropped so we
        // don't surface a recommendation for a goal they no longer track.
        store.updateGoals(["Muscle Recovery"])
        XCTAssertNil(store.profile.primaryGoal)
    }

    func test_updateGoals_keepsPrimaryGoalWhenStillSelected() {
        store.updateGoals(["Better Sleep", "Muscle Recovery"])
        store.setPrimaryGoal("Better Sleep")

        store.updateGoals(["Better Sleep", "Fat Loss"])
        XCTAssertEqual(store.profile.primaryGoal, "Better Sleep")
    }

    // MARK: - Cache invalidation via didSet

    /// Mutating `entries` directly (e.g. via toggleEntry) must invalidate the
    /// cached todayEntries so subsequent reads reflect the change. The previous
    /// implementation relied on manual `invalidateCache()` calls; the regression
    /// would be a stale cached value persisting after a mutation.
    func test_mutation_invalidatesCachedTodayEntries() {
        guard let entry = store.todayEntries.first else {
            XCTFail("Expected at least one of today's entries from sample data")
            return
        }
        let wasCompleted = entry.completed
        let priorCompletedCount = store.todayEntries.filter(\.completed).count
        store.toggleEntry(entry.id)
        let newCompletedCount = store.todayEntries.filter(\.completed).count
        let expectedDelta = wasCompleted ? -1 : 1
        XCTAssertEqual(newCompletedCount, priorCompletedCount + expectedDelta)
    }

    /// Invariant: every supported cached stat reads from the same view of
    /// in-memory state, so totalDoses must equal totalDoses-of-completed across
    /// repeated reads with no mutations between them.
    func test_cachedStats_areStableAcrossReads() {
        let a = store.totalDoses
        let b = store.totalDoses
        let c = store.currentStreak
        let d = store.currentStreak
        XCTAssertEqual(a, b)
        XCTAssertEqual(c, d)
    }

    // MARK: - Activation idempotency

    /// regenerateTodayEntries must not duplicate entries when called twice on
    /// the same calendar day. handleAppActivation wraps this — it should be
    /// safe to call repeatedly.
    func test_handleAppActivation_isIdempotent() {
        store.handleAppActivation()
        let countAfterFirst = store.entries.filter { Calendar.current.isDateInToday($0.date) }.count
        store.handleAppActivation()
        let countAfterSecond = store.entries.filter { Calendar.current.isDateInToday($0.date) }.count
        XCTAssertEqual(countAfterFirst, countAfterSecond)
    }

    /// Noon today, so an activation pinned to it and one a day later never
    /// straddle midnight however long the test runs. `Calendar.current`
    /// because that is the calendar `handleAppActivation` keys its
    /// revision day on.
    private func activationNoon() throws -> Date {
        try XCTUnwrap(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()))
    }

    func test_handleAppActivation_afterDayChange_incrementsRevision() throws {
        let now = try activationNoon()
        store.handleAppActivation(now: now)
        let before = store.revision
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))

        store.handleAppActivation(now: tomorrow)

        XCTAssertGreaterThan(store.revision, before,
                             "Strips keyed on revision must redraw after midnight")
    }

    func test_handleAppActivation_afterDayChange_incrementsTrainingRevision() throws {
        let now = try activationNoon()
        store.handleAppActivation(now: now)
        let before = store.trainingRevision
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))

        store.handleAppActivation(now: tomorrow)

        XCTAssertNotEqual(store.trainingRevision, before,
                          "The Train overview's week and 7-day map must refresh on a new day")
    }

    func test_handleAppActivation_sameDay_keepsTrainingRevision() throws {
        let now = try activationNoon()
        store.handleAppActivation(now: now)
        let before = store.trainingRevision

        store.handleAppActivation(now: now.addingTimeInterval(60))

        XCTAssertEqual(store.trainingRevision, before)
    }

    func test_handleAppActivation_withNothingToSave_stillPushesWidget() {
        store.handleAppActivation()
        let baseline = store.widgetUpdateCountForTesting

        store.handleAppActivation()

        XCTAssertGreaterThan(store.widgetUpdateCountForTesting, baseline,
                             "A rest-day activation must restamp the widget or it keeps asking to open Winday")
    }

    // MARK: - Atlas Score day boundary

    /// A meal that reached the profile without a local save (a sync pull)
    /// still counts once Atlas comes to the foreground.
    func test_handleAppActivation_mealInProfileNotYetBanked_banksTodaysPoints() {
        store.profile.atlasScore = 0
        store.profile.momentumAwardedToday = 0
        store.profile.lastMomentumAwardDay = nil
        store.profile.mealHistory = [MealEntry(
            date: Date(), category: .lunch, name: "Salad",
            calories: 500, proteinG: 30, carbsG: 40, fatG: 20, source: .manual
        )]

        store.handleAppActivation()

        XCTAssertGreaterThan(store.profile.atlasScore, 0)
        XCTAssertEqual(store.momentum.todayEarned, store.profile.momentumAwardedToday)
    }

    func test_momentumSnapshot_dayAfterAward_reportsNothingEarnedToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        let awardDay = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 22)))
        let nextMorning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 7)))
        store.profile.lastMomentumAwardDay = calendar.startOfDay(for: awardDay)
        store.profile.momentumAwardedToday = 40

        XCTAssertEqual(store.momentumSnapshot(on: awardDay, calendar: calendar).todayEarned, 40)
        XCTAssertEqual(store.momentumSnapshot(on: nextMorning, calendar: calendar).todayEarned, 0)
    }

    // MARK: - Meal reminder "Log my usual"

    /// Yesterday's dinner reminder, tapped today, fills yesterday from the
    /// day before it, not today. Production reads the device calendar, so
    /// the test does too.
    func test_repeatMeals_reminderTappedNextDay_fillsTheRemindersDay() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let dayBefore = try XCTUnwrap(calendar.date(byAdding: .day, value: -2, to: today))
        let reminder = try XCTUnwrap(calendar.date(bySettingHour: 19, minute: 0, second: 0, of: yesterday))
        let sourceDinner = try XCTUnwrap(calendar.date(bySettingHour: 18, minute: 30, second: 0, of: dayBefore))
        store.profile.mealHistory = []
        LifestyleDataLogic.logMealEntry(into: &store.profile, entry: MealEntry(
            date: sourceDinner, category: .dinner, name: "Salmon bowl",
            calories: 600, proteinG: 45, carbsG: 50, fatG: 20, source: .manual
        ))

        let copies = store.repeatMeals(.dinner, from: reminder)

        XCTAssertEqual(copies.map(\.name), ["Salmon bowl"])
        XCTAssertEqual(store.mealEntries(for: yesterday).map(\.name), ["Salmon bowl"])
        XCTAssertTrue(store.mealEntries(for: today).isEmpty)
    }

    /// A lunch logged on three of the last days is the usual, and wins
    /// over yesterday's one-off.
    func test_repeatMeals_usualMealRepeats_logsTheUsualNotYesterday() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        store.profile.mealHistory = []
        store.profile.workSchedule = nil
        for daysAgo in 2...4 {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -daysAgo, to: today))
            LifestyleDataLogic.logMealEntry(into: &store.profile, entry: MealEntry(
                date: try XCTUnwrap(calendar.date(bySettingHour: 11, minute: 30, second: 0, of: day)),
                category: .lunch, name: "Chicken and rice", calories: 650, proteinG: 50, carbsG: 70, fatG: 15, source: .manual
            ))
        }
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        LifestyleDataLogic.logMealEntry(into: &store.profile, entry: MealEntry(
            date: try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: yesterday)),
            category: .lunch, name: "Pizza", calories: 900, proteinG: 35, carbsG: 100, fatG: 35, source: .manual
        ))
        let reminder = try XCTUnwrap(calendar.date(bySettingHour: 11, minute: 0, second: 0, of: today))

        let copies = store.repeatMeals(.lunch, from: reminder)

        XCTAssertEqual(copies.map(\.name), ["Chicken and rice"])
    }

    /// "Log my usual" from Siri logs the slot's usual meal once, then
    /// says it's already in; late at night there is no slot to fill.
    func test_logUsualMealIntent_logsOnceAndKnowsTheSlot() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        store.profile.mealHistory = []
        store.profile.workSchedule = nil
        for daysAgo in 1...3 {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -daysAgo, to: today))
            LifestyleDataLogic.logMealEntry(into: &store.profile, entry: MealEntry(
                date: try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)),
                category: .lunch, name: "Chicken and rice", calories: 650, proteinG: 50, carbsG: 70, fatG: 15, source: .manual
            ))
        }
        let noon = try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 15, second: 0, of: today))
        let lateNight = try XCTUnwrap(calendar.date(bySettingHour: 23, minute: 30, second: 0, of: today))

        XCTAssertEqual(LogUsualMealIntent.log(in: store, at: noon), .logged(.lunch, names: "Chicken and rice", calories: 650))
        XCTAssertEqual(LogUsualMealIntent.log(in: store, at: noon), .alreadyLogged(.lunch))
        XCTAssertEqual(LogUsualMealIntent.log(in: store, at: lateNight), .notMealTime)
    }

    /// The notification reports "Nothing to repeat" off this empty result,
    /// so a day before with no meal in the slot must come back empty.
    func test_repeatMeals_previousDayHasNoMealInSlot_returnsNoCopies() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let reminder = try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 30, second: 0, of: today))
        let yesterdayBreakfast = try XCTUnwrap(calendar.date(bySettingHour: 8, minute: 0, second: 0, of: yesterday))
        store.profile.mealHistory = []
        LifestyleDataLogic.logMealEntry(into: &store.profile, entry: MealEntry(
            date: yesterdayBreakfast, category: .breakfast, name: "Oats",
            calories: 400, proteinG: 15, carbsG: 60, fatG: 10, source: .manual
        ))

        let copies = store.repeatMeals(.lunch, from: reminder)

        XCTAssertTrue(copies.isEmpty)
        XCTAssertTrue(store.mealEntries(for: today).isEmpty)
    }

    /// On a protocol's off-day nothing is generated, so activation must not
    /// touch `entries` — a no-op append still marks the whole dose history
    /// dirty and runs a full save on the main thread every time the app opens.
    func test_regenerateTodayEntries_onAnOffDay_leavesEntriesUntouched() {
        // Production reads the device calendar, so the off-day is picked with it too.
        let weekday = Calendar.current.component(.weekday, from: Date())
        let isoToday = weekday == 1 ? 7 : weekday - 1
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Off today",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [isoToday % 7 + 1], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: Date(),
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)
        let revision = store.revision

        store.regenerateTodayEntries()

        XCTAssertEqual(store.revision, revision)
    }

    // MARK: - Per-peptide schedule preservation

    /// Callers must pass the existing `peptideSchedules` dict when they don't
    /// intend to clear overrides. HomeView's stack-adjustment apply path was
    /// silently wiping all per-peptide schedules by relying on the default
    /// empty dict — verify the explicit pass-through preserves them.
    func test_updateProtocol_preservesExistingPeptideSchedulesWhenPassedThrough() {
        let peptide = MockPeptides.bpc157
        let override = ProtocolSchedule(
            daysOfWeek: [1, 3, 5],
            timesPerDay: 1,
            preferredTimes: ["10:00 AM"],
            customDose: "300 mcg"
        )
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Override test",
            peptides: [peptide],
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            peptideSchedules: [peptide.id: override],
            cycleLengthWeeks: 8,
            startDate: Date(),
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)

        // Re-save with the same overrides explicitly forwarded.
        store.updateProtocol(
            id: proto.id,
            name: proto.name,
            peptides: proto.peptides,
            schedule: proto.schedule,
            peptideSchedules: proto.peptideSchedules,
            cycleLengthWeeks: proto.cycleLengthWeeks,
            notes: proto.notes
        )

        let saved = store.protocols.first { $0.id == proto.id }
        XCTAssertEqual(saved?.peptideSchedules[peptide.id], override,
                       "peptideSchedules must survive an updateProtocol round-trip when explicitly passed")
    }

    // MARK: - Watch delivery idempotency

    func test_watchMarkCompleteDuplicateDelivery_doesNotUncomplete() {
        guard let entry = store.entries.first(where: { !$0.completed }) else {
            XCTFail("No incomplete entries in seed data")
            return
        }
        store.markEntryComplete(entry.id, at: Date())
        XCTAssertEqual(store.entries.first { $0.id == entry.id }?.completed, true)

        // WCSession can deliver the same action twice (sendMessage error
        // fallback re-sends via transferUserInfo). The duplicate must not
        // flip the entry back to incomplete.
        store.markEntryComplete(entry.id, at: Date())
        XCTAssertEqual(store.entries.first { $0.id == entry.id }?.completed, true)
    }

    func test_logDose_clearedNotesAndBlankDose_areStoredAsCleared() {
        guard let entry = store.entries.first else {
            XCTFail("No entries in store")
            return
        }
        store.logDose(entryId: entry.id, actualDose: "250 mcg", actualTime: nil, injectionSite: nil, notes: "Left side")
        store.logDose(entryId: entry.id, actualDose: "  ", actualTime: nil, injectionSite: nil, notes: "")

        let updated = store.entries.first { $0.id == entry.id }
        XCTAssertEqual(updated?.notes, "")
        XCTAssertNil(updated?.actualDose)
    }

    func test_watchMarkIncompleteDuplicateDelivery_doesNotComplete() {
        guard let entry = store.entries.first(where: { !$0.completed }) else {
            XCTFail("No incomplete entries in seed data")
            return
        }
        store.markEntryComplete(entry.id, at: Date())
        store.markEntryIncomplete(entry.id)
        XCTAssertEqual(store.entries.first { $0.id == entry.id }?.completed, false)

        store.markEntryIncomplete(entry.id)
        XCTAssertEqual(store.entries.first { $0.id == entry.id }?.completed, false)
    }

    func test_watchMarkComplete_recordsTapTimeAndUndoClearsIt() {
        guard let entry = store.entries.first(where: { !$0.completed }) else {
            XCTFail("No incomplete entries in seed data")
            return
        }
        let tappedAt = Date().addingTimeInterval(-3 * 3600)
        store.markEntryComplete(entry.id, at: tappedAt)
        XCTAssertEqual(store.entries.first { $0.id == entry.id }?.actualTime, tappedAt)

        // A duplicate delivery must not overwrite the original tap time.
        store.markEntryComplete(entry.id, at: Date())
        XCTAssertEqual(store.entries.first { $0.id == entry.id }?.actualTime, tappedAt)

        store.markEntryIncomplete(entry.id)
        XCTAssertNil(store.entries.first { $0.id == entry.id }?.actualTime)
    }

    func test_phoneUndoOfWatchTappedDose_clearsTapTime() {
        guard let entry = store.entries.first(where: { !$0.completed }) else {
            XCTFail("No incomplete entries in seed data")
            return
        }
        store.markEntryComplete(entry.id, at: Date().addingTimeInterval(-3600))

        // Undo from Home / Protocol detail / intents goes through the plain
        // toggle; a stale tap time would show as the untaken dose's time.
        store.toggleEntry(entry.id)

        let undone = store.entries.first { $0.id == entry.id }
        XCTAssertEqual(undone?.completed, false)
        XCTAssertNil(undone?.actualTime)
    }

    // MARK: - Dirty tracking

    func test_flushPendingSave_withNothingChanged_isANoOp() {
        // Backgrounding an untouched app used to upsert every protocol,
        // every entry and the whole profile, then reload every widget
        // timeline. Nothing dirty must mean nothing written.
        store.flushPendingSave()
        let widgetBaseline = store.widgetUpdateCountForTesting
        let watchBaseline = store.watchUpdateCountForTesting

        store.flushPendingSave()

        XCTAssertEqual(store.widgetUpdateCountForTesting, widgetBaseline,
                       "A save with nothing dirty must not rebuild the widget snapshot")
        XCTAssertEqual(store.watchUpdateCountForTesting, watchBaseline,
                       "A save with nothing dirty must not rebuild the Watch payload")
    }

    func test_flushPendingSave_afterAMutation_writesAndPushesProjections() {
        store.flushPendingSave()
        let widgetBaseline = store.widgetUpdateCountForTesting
        guard let entry = store.entries.first else {
            XCTFail("No entries in store")
            return
        }

        store.toggleEntry(entry.id)
        store.flushPendingSave()

        XCTAssertGreaterThan(store.widgetUpdateCountForTesting, widgetBaseline)
    }

    func test_mutationSurvives_aReloadFromDisk() {
        // The dirty flags gate what reaches disk, so the round trip is
        // the check that matters: a toggle must still be persisted.
        guard let entry = store.entries.first(where: { !$0.completed }) else {
            XCTFail("No incomplete entry in store")
            return
        }
        store.toggleEntry(entry.id)
        store.flushPendingSave()

        store.reloadFromDisk()

        XCTAssertEqual(store.entries.first(where: { $0.id == entry.id })?.completed, true)
    }

    func test_profileEdit_isPersisted_evenWhenEntriesAreClean() {
        store.flushPendingSave()

        store.updateProfileIdentity(name: "Dirty Tracking", bio: "")
        store.flushPendingSave()
        store.reloadFromDisk()

        XCTAssertEqual(store.profile.name, "Dirty Tracking")
    }

    func test_refreshFromStore_beforeTheDebouncedSave_keepsTheDeletion() throws {
        let proto = try XCTUnwrap(store.protocols.first)

        store.deleteProtocol(id: proto.id)
        store.refreshFromStore()

        XCTAssertFalse(store.protocols.contains { $0.id == proto.id })
        XCTAssertFalse(SwiftDataRepository.shared.loadProtocols().contains { $0.id == proto.id })
    }

    func test_refreshFromStore_whenSaveFails_keepsUnsavedEdits() throws {
        let entry = try XCTUnwrap(store.entries.first { !$0.completed })
        SwiftDataRepository.shared.forceCommitFailureForTesting = true
        defer { SwiftDataRepository.shared.forceCommitFailureForTesting = false }

        store.toggleEntry(entry.id)
        store.refreshFromStore()

        XCTAssertEqual(store.entries.first { $0.id == entry.id }?.completed, true)
    }

    // MARK: - Multi-device sync

    func test_cloudImport_afterADebouncedSave_reloadsFromDisk() async throws {
        store.updateProfileIdentity(name: "Local edit", bio: "")
        try await Task.sleep(for: .seconds(1))
        let synced = PeptideProtocol(
            id: UUID(),
            name: "Synced from iPad",
            peptides: [],
            schedule: ProtocolSchedule(daysOfWeek: [1], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 4,
            startDate: Date(),
            status: .paused,
            notes: ""
        )
        SwiftDataRepository.shared.upsertProtocols([synced])

        NotificationCenter.default.post(name: .peptideXCloudKitImportCompleted, object: nil)
        // Poll with a deadline: the refresh waits 2 s and then retries
        // while a save is pending, so a fixed sleep was either flaky on a
        // loaded runner or wasted seconds on a fast one.
        let deadline = ContinuousClock.now + .seconds(15)
        while !store.protocols.contains(where: { $0.id == synced.id }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }

        XCTAssertTrue(store.protocols.contains { $0.id == synced.id },
                      "A finished debounced save must not block the import refresh for the rest of the session")
    }

    func test_newDayActivation_withNothingToGenerate_leavesNoUnsavedProfile() async throws {
        store.profile.lastMomentumAwardDay = Calendar.current.date(byAdding: .day, value: -1, to: Date())
        store.flushPendingSave()
        XCTAssertFalse(store.hasUnsavedChanges)

        store.handleAppActivation()
        let deadline = ContinuousClock.now + .seconds(3)
        while store.hasUnsavedChanges, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }

        XCTAssertFalse(store.hasUnsavedChanges,
                       "A new day's Winday Score ledger must be saved, or CloudKit import refreshes wait all session")
    }

    func test_identityChangeToAnEmptyStore_leavesNoUnsavedProfile() {
        store.flushPendingSave()
        SwiftDataRepository.shared.deleteAll()

        store.resolveCloudAccountChange(removingLocalData: false)

        XCTAssertFalse(store.hasUnsavedChanges,
                       "The blank profile of an empty account must not hold off CloudKit import refreshes")
    }

    func test_reloadFromDisk_withProtocolAddedElsewhere_schedulesItsReminders() {
        store.profile.doseRemindersEnabled = true
        store.persistProfile()
        store.flushPendingSave()
        store.reloadFromDisk()
        let before = NotificationService.shared.requestedCount
        let synced = PeptideProtocol(
            id: UUID(),
            name: "Added on iPad",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5, 6, 7], timesPerDay: 1, preferredTimes: ["6:15 AM"]),
            cycleLengthWeeks: 4,
            startDate: Date(),
            status: .active,
            notes: ""
        )
        SwiftDataRepository.shared.upsertProtocols([synced])

        store.reloadFromDisk()

        XCTAssertEqual(NotificationService.shared.requestedCount, before + 7,
                       "A protocol synced in from another device must get one weekly reminder per scheduled day")
    }

    func test_dayRollover_withDoseRemindersOn_refillsDoseReminders() async {
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Daily",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["6:15 AM"]),
            cycleLengthWeeks: 4,
            startDate: Date(),
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)
        store.profile.doseRemindersEnabled = true
        store.flushPendingSave()
        NotificationService.shared.cancelProtocolReminders()
        XCTAssertEqual(NotificationService.shared.requestedCount, 0)

        for task in store.handleDayRollover() { await task.value }

        XCTAssertGreaterThan(NotificationService.shared.requestedCount, 0,
                             "The refresh after midnight must refill reminders without Winday being opened")
    }

    func test_scheduledID_sameDoseSlot_isIdenticalOnEveryDevice() {
        let protocolId = UUID()
        let peptideId = UUID()
        let slot = Date(timeIntervalSince1970: 1_760_000_000)

        let iPhone = ProtocolEntry.scheduledID(protocolId: protocolId, peptideId: peptideId, date: slot, calendar: .current)
        let iPad = ProtocolEntry.scheduledID(protocolId: protocolId, peptideId: peptideId, date: slot, calendar: .current)
        let laterSlot = ProtocolEntry.scheduledID(
            protocolId: protocolId, peptideId: peptideId, date: slot.addingTimeInterval(3600), calendar: .current
        )

        XCTAssertEqual(iPhone, iPad)
        XCTAssertNotEqual(iPhone, laterSlot)
    }

    func test_collapsingDuplicateIDs_twoDevicesRows_keepsTheLoggedOne() {
        let pending = ProtocolEntry(
            id: UUID(), protocolId: UUID(), peptide: MockPeptides.bpc157,
            date: Date(), dose: "250 mcg", notes: "", completed: false
        )
        var logged = pending
        logged.completed = true

        let collapsed = SwiftDataRepository.collapsingDuplicateIDs([pending, logged])

        XCTAssertEqual(collapsed.count, 1)
        XCTAssertEqual(collapsed.first?.completed, true)
    }

    func test_updateProtocolStatus_withDuplicateStoredRows_survivesSaveAndReload() throws {
        let proto = try XCTUnwrap(store.protocols.first { $0.status == .active })
        let context = try XCTUnwrap(SwiftDataRepository.shared.contextForTesting)
        context.insert(try StoredProtocol.make(from: proto))
        try context.save()
        store.reloadFromDisk()
        XCTAssertEqual(store.protocols.filter { $0.id == proto.id }.count, 1)

        store.updateProtocolStatus(id: proto.id, to: .paused)
        store.flushPendingSave()
        store.reloadFromDisk()

        XCTAssertEqual(store.protocols.first { $0.id == proto.id }?.status, .paused)
    }

    func test_save_afterProtocolDeletedOnAnotherDevice_doesNotRecreateIt() throws {
        store.flushPendingSave()
        let deleted = try XCTUnwrap(store.protocols.first)
        let deletedID = deleted.id
        let context = try XCTUnwrap(SwiftDataRepository.shared.contextForTesting)
        try context.delete(model: StoredProtocol.self, where: #Predicate { $0.id == deletedID })
        try context.delete(model: StoredEntry.self, where: #Predicate { $0.protocolId == deletedID })
        try context.save()
        let survivor = try XCTUnwrap(store.protocols.first { $0.id != deletedID })

        store.extendProtocol(id: survivor.id, byWeeks: 1)
        store.flushPendingSave()

        XCTAssertFalse(SwiftDataRepository.shared.loadProtocols().contains { $0.id == deletedID })
        XCTAssertFalse(SwiftDataRepository.shared.loadEntries().contains { $0.protocolId == deletedID })
        XCTAssertFalse(store.protocols.contains { $0.id == deletedID })
    }

    func test_deleteProtocol_alsoDeletesItsRowsNotLoadedInMemory() throws {
        let proto = try XCTUnwrap(store.protocols.first)
        let syncedIn = ProtocolEntry(
            id: UUID(), protocolId: proto.id, peptide: MockPeptides.bpc157,
            date: Date(), dose: "250 mcg", notes: "", completed: false
        )
        SwiftDataRepository.shared.upsertEntries([syncedIn])

        store.deleteProtocol(id: proto.id)
        store.flushPendingSave()

        XCTAssertFalse(SwiftDataRepository.shared.loadEntries().contains { $0.protocolId == proto.id })
    }

    // MARK: - Custom peptides

    func test_addCustomPeptide_whenStoredLibraryUnreadable_keepsTheFileIntact() throws {
        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let url = documents.appendingPathComponent("custom-peptides.json")
        let unreadable = Data("not a peptide list".utf8)
        try unreadable.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let launchedLocked = DataStore()
        launchedLocked.addCustomPeptide(MockPeptides.bpc157)

        XCTAssertEqual(try Data(contentsOf: url), unreadable,
                       "An unread library must not be replaced by the one peptide added this session")
        XCTAssertEqual(launchedLocked.lastError, DataStore.saveFailureMessage)
    }

    // MARK: - Travel mode

    func test_applyTravelShift_movesTodaysPendingDoseToTheShiftedTime() {
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Travel test",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: Date(),
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)

        store.applyTravelShift(toTimezone: TimeZone.current.identifier, minutesDelta: 120)

        let todays = store.entries.filter { $0.protocolId == proto.id && Calendar.current.isDateInToday($0.date) }
        XCTAssertEqual(todays.map { Calendar.current.component(.hour, from: $0.date) }, [10],
                       "Today's already-generated dose must move with the schedule")
    }

    func test_acknowledgeTimezone_movesOldZoneDoseBackToLocalWallClock() throws {
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Keep test",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: Date(),
            status: .active,
            notes: ""
        )
        store.addProtocol(proto)
        // Entry generated before the flight: 8:00 in the old zone reads
        // as 13:00 here, and carries the slot id the old zone gave it,
        // which is the id the regenerated 8:00 dose gets here.
        let oldZoneTime = try XCTUnwrap(Calendar.current.date(bySettingHour: 13, minute: 0, second: 0, of: Date()))
        var oldZoneCalendar = Calendar(identifier: .gregorian)
        oldZoneCalendar.timeZone = try XCTUnwrap(
            TimeZone(secondsFromGMT: TimeZone.current.secondsFromGMT(for: oldZoneTime) - 5 * 3600)
        )
        let slotID = ProtocolEntry.scheduledID(
            protocolId: proto.id, peptideId: MockPeptides.bpc157.id,
            date: oldZoneTime, calendar: oldZoneCalendar
        )
        store.entries.removeAll { $0.protocolId == proto.id }
        store.entries.append(ProtocolEntry(
            id: slotID, protocolId: proto.id, peptide: MockPeptides.bpc157,
            date: oldZoneTime, dose: "250 mcg", notes: "", completed: false
        ))
        store.flushPendingSave()

        store.acknowledgeTimezone(TimeZone.current.identifier)
        store.flushPendingSave()
        store.reloadFromDisk()

        let todays = store.entries.filter { $0.protocolId == proto.id && Calendar.current.isDateInToday($0.date) }
        XCTAssertEqual(todays.map { Calendar.current.component(.hour, from: $0.date) }, [8],
                       "Keep must put today's dose at the wall-clock time its reminder fires, on disk too")
    }

    func test_toggleOneEntry_otherEntryEditedOnDisk_keepsDiskEdit() throws {
        store.flushPendingSave()
        let toggled = try XCTUnwrap(store.entries.first)
        let untouched = try XCTUnwrap(store.entries.first { $0.id != toggled.id })
        let context = try XCTUnwrap(SwiftDataRepository.shared.contextForTesting)
        let untouchedID = untouched.id
        let rows = try context.fetch(FetchDescriptor<StoredEntry>(predicate: #Predicate { $0.id == untouchedID }))
        let row = try XCTUnwrap(rows.first)
        row.notes = "Edited on another device"
        try context.save()

        store.toggleEntry(toggled.id)
        store.flushPendingSave()

        XCTAssertEqual(row.notes, "Edited on another device",
                       "A save must write only the doses this device changed")
    }

    // MARK: - Persistence failure must not update projections

    func test_performSaveNow_widgetAndWatchNotUpdated_whenCommitFails() {
        let repo = SwiftDataRepository.shared
        guard let entry = store.entries.first else {
            XCTFail("No entries in store")
            return
        }

        repo.forceCommitFailureForTesting = true
        store.toggleEntry(entry.id)
        let widgetBaseline = store.widgetUpdateCountForTesting
        let watchBaseline = store.watchUpdateCountForTesting
        store.flushPendingSave()

        XCTAssertTrue(repo.commitDidFail, "Forced commit failure must be reported")
        XCTAssertEqual(store.widgetUpdateCountForTesting, widgetBaseline,
                       "Widget projection must not update when persistence fails")
        XCTAssertEqual(store.watchUpdateCountForTesting, watchBaseline,
                       "Watch projection must not update when persistence fails")
        XCTAssertEqual(store.lastError, DataStore.saveFailureMessage,
                       "The user-visible save-failure banner must still surface")

        // Recovery: once persistence succeeds again the projections push
        // and the banner clears.
        repo.forceCommitFailureForTesting = false
        store.flushPendingSave()
        XCTAssertGreaterThan(store.widgetUpdateCountForTesting, widgetBaseline)
        XCTAssertGreaterThan(store.watchUpdateCountForTesting, watchBaseline)
        XCTAssertNil(store.lastError)
    }

    // MARK: - Fixtures

    private func fixtureProtocol(_ status: ProtocolStatus) -> PeptideProtocol {
        PeptideProtocol(
            id: UUID(),
            name: "Fixture \(status)",
            peptides: [],
            schedule: ProtocolSchedule(daysOfWeek: Array(1...7), timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 4,
            startDate: Date(),
            status: status,
            notes: ""
        )
    }

    private func fixtureEntry(_ proto: PeptideProtocol, daysAgo: Int, completed: Bool) -> ProtocolEntry {
        let calendar = Calendar.current
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
        return ProtocolEntry(
            id: UUID(),
            protocolId: proto.id,
            peptide: MockPeptides.bpc157,
            date: calendar.date(byAdding: .day, value: -daysAgo, to: noon) ?? noon,
            dose: "250mcg",
            notes: "",
            completed: completed
        )
    }
}
