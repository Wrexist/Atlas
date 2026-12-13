import XCTest
import UserNotifications
@testable import Peptide

final class NotificationUrgencyTests: XCTestCase {

    private func defaults(_ name: String) throws -> UserDefaults {
        let suite = "NotificationUrgencyTests.\(name)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func test_relevance_ranksDoseAboveRoutineAboveLightAboveCanWait() {
        XCTAssertGreaterThan(NotificationUrgency.dose.relevanceScore, NotificationUrgency.routine.relevanceScore)
        XCTAssertGreaterThan(NotificationUrgency.routine.relevanceScore, NotificationUrgency.light.relevanceScore)
        XCTAssertGreaterThan(NotificationUrgency.light.relevanceScore, NotificationUrgency.canWait.relevanceScore)
    }

    func test_canWaitWithQuietOn_isPassive() {
        XCTAssertEqual(NotificationUrgency.canWait.interruptionLevel(quiet: true), .passive)
    }

    func test_canWaitWithQuietOff_keepsSound() {
        XCTAssertEqual(NotificationUrgency.canWait.interruptionLevel(quiet: false), .active)
    }

    func test_doseRoutineAndLight_neverPassive() {
        for urgency in [NotificationUrgency.dose, .routine, .light] {
            XCTAssertEqual(urgency.interruptionLevel(quiet: true), .active)
        }
    }

    func test_quietSettingUnset_defaultsOn() throws {
        XCTAssertTrue(NotificationUrgency.isQuietEnabled(defaults: try defaults("unset")))
    }

    func test_quietSettingTurnedOff_appliesActiveLevel() throws {
        let store = try defaults("off")
        store.set(false, forKey: NotificationUrgency.quietSettingKey)
        let content = UNMutableNotificationContent()
        NotificationUrgency.canWait.apply(to: content, defaults: store)
        XCTAssertEqual(content.interruptionLevel, .active)
        XCTAssertEqual(content.relevanceScore, 0.1, accuracy: 0.0001)
    }
}
