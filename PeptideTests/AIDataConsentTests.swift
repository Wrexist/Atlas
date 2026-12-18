import XCTest
@testable import Peptide

/// `AIDataConsent` gates what leaves the device. A derived summary — the
/// diet coach's or Ask Atlas's — must not ride on consent given to the
/// research chat, nor on the other summary's.
final class AIDataConsentTests: XCTestCase {

    override func setUp() {
        super.setUp()
        AIDataConsent.revoke()
    }

    override func tearDown() {
        AIDataConsent.revoke()
        super.tearDown()
    }

    func test_generalConsentOnly_blocksCoachSummary() {
        AIDataConsent.grant()

        XCTAssertTrue(AIDataConsent.allowsSend(attaching: nil))
        XCTAssertFalse(AIDataConsent.allowsSend(attaching: .nutrition))
        XCTAssertFalse(AIDataConsent.isCoachSummaryGranted)
    }

    func test_coachSummaryConsent_allowsBothKindsOfSend() {
        AIDataConsent.grantCoachSummary()

        XCTAssertTrue(AIDataConsent.allowsSend(attaching: .nutrition))
        XCTAssertTrue(AIDataConsent.allowsSend(attaching: nil))
    }

    func test_biologyGrantFromBeforeTheWiderSummary_asksAgain() {
        AIDataConsent.grant()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "aiBiologySummaryConsentAt")

        XCTAssertFalse(AIDataConsent.allowsSend(attaching: .biology),
                       "The Biology summary now carries more than that grant disclosed")

        AIDataConsent.grantBiologySummary()
        XCTAssertTrue(AIDataConsent.allowsSend(attaching: .biology))
    }

    func test_biologyGrantFromBeforeTheWeeklyBodyFacts_asksAgain() {
        AIDataConsent.grant()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "aiBiologySummaryConsentAt.v2")

        XCTAssertFalse(AIDataConsent.isBiologySummaryGranted,
                       "That grant didn't disclose the weekly summary's body facts")
    }

    func test_biologyGrantFromBeforeLabResults_asksAgain() {
        AIDataConsent.grant()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "aiBiologySummaryConsentAt.v3")

        XCTAssertFalse(AIDataConsent.isBiologySummaryGranted,
                       "That grant didn't disclose lab results, waist or the diet phase")

        AIDataConsent.revoke()
        XCTAssertNil(UserDefaults.standard.object(forKey: "aiBiologySummaryConsentAt.v3"))
    }

    func test_biologyGrantFromBeforeTheWeeksBehavior_asksAgain() {
        AIDataConsent.grant()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "aiBiologySummaryConsentAt.v4")

        XCTAssertFalse(AIDataConsent.isBiologySummaryGranted,
                       "That grant didn't disclose day results, habits, the plan or the top lift")
        XCTAssertTrue(AIDataConsent.isWeeklyBodyFactsGranted,
                      "v4 disclosed the weekly body facts; the behavior bump must not drop them")

        AIDataConsent.revoke()
        XCTAssertNil(UserDefaults.standard.object(forKey: "aiBiologySummaryConsentAt.v4"))
    }

    func test_v3BiologyGrant_stillCoversWeeklyBodyFacts() {
        AIDataConsent.grant()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "aiBiologySummaryConsentAt.v3")

        XCTAssertTrue(AIDataConsent.isWeeklyBodyFactsGranted,
                      "v3 disclosed the weekly body facts; the lab bump must not drop them")
    }

    func test_v2BiologyGrant_doesNotCoverWeeklyBodyFacts() {
        AIDataConsent.grant()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "aiBiologySummaryConsentAt.v2")

        XCTAssertFalse(AIDataConsent.isWeeklyBodyFactsGranted)
    }

    func test_revoke_clearsRetiredBiologyGrant() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "aiBiologySummaryConsentAt")

        AIDataConsent.revoke()

        XCTAssertNil(UserDefaults.standard.object(forKey: "aiBiologySummaryConsentAt"))
    }

    func test_noConsent_blocksEverySend() {
        XCTAssertFalse(AIDataConsent.allowsSend(attaching: nil))
        XCTAssertFalse(AIDataConsent.allowsSend(attaching: .nutrition))
    }

    func test_revoke_clearsCoachSummaryConsent() {
        AIDataConsent.grantCoachSummary()
        AIDataConsent.revoke()

        XCTAssertFalse(AIDataConsent.isGranted)
        XCTAssertFalse(AIDataConsent.isCoachSummaryGranted)
    }

    func test_coachConsent_doesNotCoverBiologySummary() {
        AIDataConsent.grantCoachSummary()

        XCTAssertFalse(AIDataConsent.allowsSend(attaching: .biology))
    }

    func test_biologyConsent_allowsChatAndBiologyButNotCoach() {
        AIDataConsent.grantBiologySummary()

        XCTAssertTrue(AIDataConsent.allowsSend(attaching: .biology))
        XCTAssertTrue(AIDataConsent.allowsSend(attaching: nil))
        XCTAssertFalse(AIDataConsent.allowsSend(attaching: .nutrition))
    }

    func test_revoke_clearsBiologySummaryConsent() {
        AIDataConsent.grantBiologySummary()
        AIDataConsent.revoke()

        XCTAssertFalse(AIDataConsent.isBiologySummaryGranted)
    }
}
