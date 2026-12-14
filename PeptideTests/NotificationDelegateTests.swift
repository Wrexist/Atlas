import XCTest
import UserNotifications
@testable import Peptide

@MainActor
final class NotificationDelegateTests: XCTestCase {

    private let protocolId = UUID()
    private let calendar = Calendar.current

    private func date(daysAgo: Int, hour: Int, minute: Int, from now: Date) -> Date {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func entry(_ peptide: Peptide, at date: Date, protocolId: UUID? = nil, completed: Bool = false) -> ProtocolEntry {
        ProtocolEntry(
            id: UUID(),
            protocolId: protocolId ?? self.protocolId,
            peptide: peptide,
            date: date,
            dose: "250mcg",
            notes: "",
            completed: completed
        )
    }

    func test_entriesDue_combinedReminder_returnsEveryPeptideInTheSlot() {
        let now = calendar.date(bySettingHour: 8, minute: 5, second: 0, of: Date())!
        let slot = date(daysAgo: 0, hour: 8, minute: 0, from: now)
        let bpc = entry(MockPeptides.bpc157, at: slot)
        let tb = entry(MockPeptides.tb500, at: slot)
        let otherProtocol = entry(MockPeptides.semax, at: slot, protocolId: UUID())
        let alreadyTaken = entry(MockPeptides.ghkCu, at: slot, completed: true)

        let due = NotificationDelegate.entriesDue(
            in: [bpc, tb, otherProtocol, alreadyTaken],
            protocolId: protocolId,
            hour: 8,
            minute: 0,
            now: now
        )

        XCTAssertEqual(Set(due.map(\.id)), [bpc.id, tb.id])
    }

    func test_entriesDue_doseTimeShiftedSinceDelivery_isEmptyAndSlotNotLogged() {
        let now = calendar.date(bySettingHour: 8, minute: 5, second: 0, of: Date())!
        let shifted = entry(MockPeptides.bpc157, at: date(daysAgo: 0, hour: 7, minute: 30, from: now))

        let due = NotificationDelegate.entriesDue(in: [shifted], protocolId: protocolId, hour: 8, minute: 0, now: now)
        let logged = NotificationDelegate.isSlotLogged(in: [shifted], protocolId: protocolId, hour: 8, minute: 0, now: now)

        XCTAssertTrue(due.isEmpty)
        XCTAssertFalse(logged, "nothing matched, so the user must be told the dose wasn't logged")
    }

    func test_isSlotLogged_doseAlreadyTaken_isTrue() {
        let now = calendar.date(bySettingHour: 8, minute: 5, second: 0, of: Date())!
        let taken = entry(MockPeptides.bpc157, at: date(daysAgo: 0, hour: 8, minute: 0, from: now), completed: true)

        XCTAssertTrue(NotificationDelegate.isSlotLogged(in: [taken], protocolId: protocolId, hour: 8, minute: 0, now: now))
    }

    func test_entriesDue_todaysSlotStillAhead_returnsYesterdaysDose() {
        let now = calendar.date(bySettingHour: 20, minute: 30, second: 0, of: Date())!
        let yesterday = entry(MockPeptides.bpc157, at: date(daysAgo: 1, hour: 20, minute: 45, from: now))
        let today = entry(MockPeptides.bpc157, at: date(daysAgo: 0, hour: 20, minute: 45, from: now))

        let due = NotificationDelegate.entriesDue(
            in: [yesterday, today],
            protocolId: protocolId,
            hour: 20,
            minute: 45,
            now: now
        )

        XCTAssertEqual(due.map(\.id), [yesterday.id])
    }

    func test_entriesDue_todaysSlotPassed_returnsTodaysDose() {
        let now = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: Date())!
        let yesterday = entry(MockPeptides.bpc157, at: date(daysAgo: 1, hour: 20, minute: 45, from: now))
        let today = entry(MockPeptides.bpc157, at: date(daysAgo: 0, hour: 20, minute: 45, from: now))

        let due = NotificationDelegate.entriesDue(
            in: [yesterday, today],
            protocolId: protocolId,
            hour: 20,
            minute: 45,
            now: now
        )

        XCTAssertEqual(due.map(\.id), [today.id])
    }

    func test_entriesDue_noMatchingSlot_returnsEmpty() {
        let now = Date()
        let other = entry(MockPeptides.bpc157, at: date(daysAgo: 0, hour: 9, minute: 15, from: now))

        let due = NotificationDelegate.entriesDue(
            in: [other],
            protocolId: protocolId,
            hour: 8,
            minute: 0,
            now: now
        )

        XCTAssertTrue(due.isEmpty)
    }

    // MARK: - Open actions

    func test_routesDeepLink_bodyTapAndOpenActions_route() {
        XCTAssertTrue(NotificationDelegate.routesDeepLink(UNNotificationDefaultActionIdentifier))
        XCTAssertTrue(NotificationDelegate.routesDeepLink(FridgeReminderScheduler.openFridgeAction))
        XCTAssertTrue(NotificationDelegate.routesDeepLink(WeeklySummaryNotificationScheduler.openSummaryAction))
    }

    func test_routesDeepLink_dismissAndInPlaceActions_doNotRoute() {
        XCTAssertFalse(NotificationDelegate.routesDeepLink(UNNotificationDismissActionIdentifier))
        XCTAssertFalse(NotificationDelegate.routesDeepLink(FastingStore.endFastAction))
        XCTAssertFalse(NotificationDelegate.routesDeepLink(DailyReminderScheduler.eatBoxAction))
    }

    // MARK: - Categories

    func test_prepBoxCategory_offersEatAPrepBox() {
        let category = DailyReminderScheduler.categories.first { $0.identifier == PrepBoxReminderScheduler.categoryID }
        XCTAssertEqual(category?.actions.map(\.identifier), [DailyReminderScheduler.eatBoxAction])
    }

    func test_everydayCategories_keepTheirActionsFirst_andFitFourActions() {
        let categories = DailyReminderScheduler.categories
        XCTAssertTrue(categories.allSatisfy { $0.actions.count <= 4 })
        let meal = categories.first { $0.identifier == DailyReminderScheduler.mealRepeatCategoryID }
        XCTAssertEqual(
            meal?.actions.map(\.identifier),
            [DailyReminderScheduler.repeatMealAction, DailyReminderScheduler.scanMealAction, LaterReminderEngine.Choice.inAnHour.rawValue]
        )
        let afterWork = categories.first {
            $0.identifier == DailyReminderScheduler.mealRepeatCategoryID + DailyReminderScheduler.afterWorkCategorySuffix
        }
        XCTAssertEqual(afterWork?.actions.last?.identifier, LaterReminderEngine.Choice.afterWork.rawValue)
    }

    func test_mealRepeatBoxCategory_hasNoRoomForAfterWork() {
        let ids = DailyReminderScheduler.categories.map(\.identifier)
        XCTAssertFalse(ids.contains(DailyReminderScheduler.mealRepeatBoxCategoryID + DailyReminderScheduler.afterWorkCategorySuffix))
        let trigger = ReminderTriggerEngine.Trigger(key: "w2", components: DateComponents(hour: 12), repeats: false, nextFireDate: Date())
        XCTAssertEqual(
            DailyReminderScheduler.category(DailyReminderScheduler.mealRepeatBoxCategoryID, for: trigger, work: nil, calendar: calendar),
            DailyReminderScheduler.mealRepeatBoxCategoryID
        )
    }

    func test_standaloneReminderCategories_eachOfferTheirAction() {
        XCTAssertEqual(FridgeReminderScheduler.category.actions.map(\.identifier), [FridgeReminderScheduler.openFridgeAction])
        XCTAssertEqual(FastingStore.reminderCategory.actions.map(\.identifier), [FastingStore.endFastAction])
        XCTAssertEqual(
            WeeklySummaryNotificationScheduler.category.actions.map(\.identifier),
            [WeeklySummaryNotificationScheduler.openSummaryAction]
        )
    }
}
