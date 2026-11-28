import XCTest
@testable import Peptide

/// The goal date merges last-write-wins on its own timestamp, so a date
/// cleared on one device stays cleared after a sync.
final class GoalDateMergeTests: XCTestCase {

    private let earlier = Date(timeIntervalSince1970: 1_790_000_000)
    private let later = Date(timeIntervalSince1970: 1_790_100_000)
    private let goal = Date(timeIntervalSince1970: 1_800_000_000)

    private func profile(goalDate: Date?, updatedAt: Date?) -> UserProfile {
        var profile = UserProfile.fresh
        profile.goalDate = goalDate
        profile.goalDateUpdatedAt = updatedAt
        return profile
    }

    func test_reconcile_clearedMoreRecently_staysCleared() {
        let primary = profile(goalDate: nil, updatedAt: later)
        let other = profile(goalDate: goal, updatedAt: earlier)
        XCTAssertNil(ProfileMergeEngine.reconcile(primary, with: other).goalDate)
    }

    func test_reconcile_otherSetMoreRecently_takesOthersDate() {
        let primary = profile(goalDate: nil, updatedAt: earlier)
        let other = profile(goalDate: goal, updatedAt: later)
        let merged = ProfileMergeEngine.reconcile(primary, with: other)
        XCTAssertEqual(merged.goalDate, goal)
        XCTAssertEqual(merged.goalDateUpdatedAt, later)
    }

    func test_reconcile_neitherStamped_keepsFirstNonNil() {
        let primary = profile(goalDate: nil, updatedAt: nil)
        let other = profile(goalDate: goal, updatedAt: nil)
        XCTAssertEqual(ProfileMergeEngine.reconcile(primary, with: other).goalDate, goal)
    }

    func test_reconcile_onlyPrimaryStampedAndCleared_ignoresUnstampedOldDate() {
        let primary = profile(goalDate: nil, updatedAt: earlier)
        let other = profile(goalDate: goal, updatedAt: nil)
        XCTAssertNil(ProfileMergeEngine.reconcile(primary, with: other).goalDate)
    }
}
