import XCTest
@testable import Peptide

final class CoachingMessageEngineTests: XCTestCase {

    // MARK: - Priority cascade

    func test_pick_noProtocols_returnsWelcome() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: false,
            healthConnected: true,
            recoveryScore: 90,        // ignored
            sleepHours: 8,            // ignored
            adherenceRatio: 1.0       // ignored
        ))
        XCTAssertEqual(msg.tone, .welcome)
        XCTAssertEqual(msg.eyebrow, "WELCOME")
        XCTAssertEqual(msg.kind, .welcome)
    }

    func test_pick_noHealthConnection_returnsConnectPrompt() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true,
            healthConnected: false
        ))
        XCTAssertEqual(msg.eyebrow, "GET STARTED")
        XCTAssertEqual(msg.kind, .connectHealth)
        XCTAssertEqual(msg.icon, "heart.text.square.fill")
    }

    func test_pick_strongRecovery_returnsPositiveCoaching() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true,
            healthConnected: true,
            recoveryScore: 88,
            nextDoseAbbreviation: "BPC-157",
            nextDoseTimeDisplay: "8:00 PM"
        ))
        XCTAssertEqual(msg.tone, .positive)
        XCTAssertEqual(msg.kind, .strongRecovery)
    }

    /// The ring above shows the score and the doses card the time, so
    /// the coaching line repeats neither.
    func test_pick_strongRecovery_doesNotRepeatScoreOrDoseTime() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true,
            healthConnected: true,
            recoveryScore: 88,
            nextDoseAbbreviation: "BPC-157",
            nextDoseTimeDisplay: "8:00 PM"
        ))
        XCTAssertFalse(msg.title.contains("88"), msg.title)
        XCTAssertFalse(msg.body?.contains("8:00 PM") ?? false)
    }

    func test_pick_weakRecovery_returnsCautionary() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true,
            healthConnected: true,
            recoveryScore: 28
        ))
        XCTAssertEqual(msg.tone, .cautionary)
        XCTAssertTrue(msg.title.contains("28%"))
    }

    /// Short sleep wins over mid-range recovery — the user needs the
    /// sleep signal more than a generic "you're on track" line.
    func test_pick_midRecoveryShortSleep_prioritisesSleep() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true,
            healthConnected: true,
            recoveryScore: 60,
            sleepHours: 5.2
        ))
        XCTAssertEqual(msg.icon, "bed.double.fill")
        XCTAssertTrue(msg.title.contains("5.2"))
    }

    /// After 6pm with pending doses → catch-up prompt regardless of
    /// other signals (other than priority winners above).
    func test_pick_lateInDayWithPending_returnsCatchUp() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true,
            healthConnected: true,
            recoveryScore: 60,         // mid, skips earlier branches
            sleepHours: 7.5,            // fine, skips short-sleep
            pendingDoseCount: 2,
            hourOfDay: 20
        ))
        XCTAssertEqual(msg.icon, "clock.badge.exclamationmark.fill")
        XCTAssertTrue(msg.title.contains("2"))
    }

    /// Default branch — everything fine, day not late, no pending.
    func test_pick_onTrack_returnsPositiveOnTrack() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true,
            healthConnected: true,
            recoveryScore: 65,
            sleepHours: 7.5,
            pendingDoseCount: 0,
            nextDoseAbbreviation: "CJC-1295",
            nextDoseTimeDisplay: "10:00 AM",
            hourOfDay: 9
        ))
        XCTAssertEqual(msg.tone, .positive)
        XCTAssertEqual(msg.eyebrow, "ON TRACK")
        XCTAssertTrue(msg.body?.contains("CJC-1295") ?? false)
    }

    // MARK: - Edge cases

    /// Sleep of zero (treated as "no data") must not trigger the
    /// short-sleep branch — that's reserved for actual short nights.
    func test_pick_zeroSleep_skipsShortSleepBranch() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true,
            healthConnected: true,
            recoveryScore: 60,
            sleepHours: 0
        ))
        XCTAssertNotEqual(msg.icon, "bed.double.fill")
    }

    /// Late in day but no pending doses → on-track, not catch-up.
    func test_pick_lateInDayNoPending_returnsOnTrack() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true,
            healthConnected: true,
            recoveryScore: 65,
            sleepHours: 7.5,
            pendingDoseCount: 0,
            hourOfDay: 22
        ))
        XCTAssertEqual(msg.eyebrow, "ON TRACK")
    }

    // MARK: - Goal-neutral copy

    func test_pick_newMemberWithoutProtocols_welcomeDoesNotAskForProtocol() {
        let msg = CoachingMessageEngine.pick(context: .init(hasProtocols: false, healthConnected: true, memberDays: 1))
        XCTAssertEqual(msg.kind, .welcome)
        XCTAssertFalse(msg.title.localizedCaseInsensitiveContains("protocol"))
        XCTAssertNil(msg.action)
    }

    func test_pick_noProtocolsHealthConnectedNormalRecovery_doesNotMentionDoses() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: false,
            healthConnected: true,
            recoveryScore: 60,
            sleepHours: 7.5,
            hourOfDay: 10,
            memberDays: 60
        ))
        XCTAssertEqual(msg.kind, .onTrack)
        XCTAssertFalse(msg.body?.localizedCaseInsensitiveContains("dose") ?? false)
    }

    func test_pick_catchUp_doesNotClaimActualTimeLogging() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true, healthConnected: true, recoveryScore: 60, pendingDoseCount: 2, hourOfDay: 20
        ))
        XCTAssertEqual(msg.kind, .catchUp)
        XCTAssertEqual(msg.action, .scrollToDoses)
        XCTAssertFalse(msg.body?.contains("actual time") ?? true)
    }

    func test_pick_noHealthConnectionWithoutProtocols_doesNotPitchProtocolCorrelations() {
        let msg = CoachingMessageEngine.pick(context: .init(hasProtocols: false, healthConnected: false, memberDays: 60))
        XCTAssertEqual(msg.kind, .connectHealth)
        XCTAssertFalse(msg.body?.localizedCaseInsensitiveContains("protocol") ?? true)
    }

    func test_pick_noHealthConnectionWithProtocols_mentionsProtocolCorrelations() {
        let msg = CoachingMessageEngine.pick(context: .init(hasProtocols: true, healthConnected: false))
        XCTAssertTrue(msg.body?.localizedCaseInsensitiveContains("protocol") ?? false)
    }

    func test_pick_onTrackWithOverdueDoseAndNoUpcoming_promptsToLogInsteadOfClaimingNoneDue() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: true, healthConnected: true, recoveryScore: 60, pendingDoseCount: 1, hourOfDay: 14
        ))
        XCTAssertEqual(msg.kind, .onTrack)
        XCTAssertEqual(msg.body, "Tap a dose below to log it.")
    }

    func test_pick_noHealthConnection_offersConnectAction() {
        let msg = CoachingMessageEngine.pick(context: .init(hasProtocols: true, healthConnected: false))
        XCTAssertEqual(msg.kind, .connectHealth)
        XCTAssertEqual(msg.action, .connectHealth)
    }

    // MARK: - Rest and lighter days

    func test_pick_strongRecoveryOnRestDay_doesNotSayPush() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: false, healthConnected: true, recoveryScore: 88, memberDays: 30, isRestDay: true
        ))
        XCTAssertEqual(msg.kind, .strongRecovery)
        XCTAssertFalse(msg.body?.contains("push") ?? false, msg.body ?? "")
        XCTAssertTrue(msg.body?.contains("Rest day") ?? false, msg.body ?? "")
    }

    func test_pick_strongRecoveryOnLighterDay_keepsTheSessionShort() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: false, healthConnected: true, recoveryScore: 88, memberDays: 30, lighterDay: .lateShift
        ))
        XCTAssertFalse(msg.body?.contains("push") ?? false, msg.body ?? "")
        XCTAssertTrue(msg.body?.contains("short") ?? false, msg.body ?? "")
    }

    func test_pick_strongRecoveryOnUsualTrainingDay_stillSaysPush() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: false, healthConnected: true, recoveryScore: 88, memberDays: 30
        ))
        XCTAssertTrue(msg.body?.contains("push") ?? false, msg.body ?? "")
    }

    func test_pick_weakRecoveryOnRestDay_saysRest() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: false, healthConnected: true, recoveryScore: 30, memberDays: 30, isRestDay: true
        ))
        XCTAssertEqual(msg.kind, .weakRecovery)
        XCTAssertFalse(msg.body?.contains("easier day") ?? false, msg.body ?? "")
    }

    func test_pick_steadyRecoveryOnRestDay_doesNotCallItATrainingDay() {
        let msg = CoachingMessageEngine.pick(context: .init(
            hasProtocols: false, healthConnected: true, recoveryScore: 60, memberDays: 30, isRestDay: true
        ))
        XCTAssertEqual(msg.kind, .onTrack)
        XCTAssertFalse(msg.body?.contains("training day") ?? false, msg.body ?? "")
    }
}
