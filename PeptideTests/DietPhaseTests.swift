import XCTest
@testable import Peptide

/// Calories from a planned weekly rate, the rate's soft limits, its sync,
/// and the check-in's pace line.
@MainActor
final class DietPhaseTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Sunday Jan 11 2026, noon UTC. Week 0 is Mon Jan 5 – Sun Jan 11.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 11, hour: 12))!
    }

    private func weigh(_ dayOffset: Int, _ kg: Double) -> WeightEntry {
        let start = calendar.startOfDay(for: now)
        return WeightEntry(date: calendar.date(byAdding: .hour, value: dayOffset * 24 + 8, to: start)!, kg: kg)
    }

    /// 80 kg male: BMR 1,780 kcal, so the safety floor is 1,780.
    private let metrics = BodyMetrics(
        weightKg: 80, heightCm: 180, age: 30,
        sex: .male, activityLevel: .moderate, unit: .metric
    )

    private func phase(_ direction: DietPhase.Direction, _ basisPoints: Int? = nil) -> DietPhase {
        DietPhase(direction: direction, weeklyBasisPoints: basisPoints, updatedAt: now)
    }

    private func targets(_ phase: DietPhase) -> NutritionTargets? {
        NutritionMath.recommendedTargets(for: metrics, goalRaw: nil, maintenanceKcal: 2500, phase: phase)
    }

    // MARK: - Muscle deficit guard

    func test_slowsMuscleGain_halfPercentAt80kg_staysQuiet() {
        // 0.5 % of 80 kg = 440 kcal a day, under both caps.
        XCTAssertFalse(phase(.lose, 50).slowsMuscleGain(atKg: 80, goalRaw: "buildMuscle"))
    }

    func test_slowsMuscleGain_overHalfPercentAt60kg_flagsTheRate() {
        // 0.55 % of 60 kg = 363 kcal: under 500 but over the 0.5 % cap (330).
        XCTAssertTrue(phase(.lose, 55).slowsMuscleGain(atKg: 60, goalRaw: "buildMuscle"))
    }

    func test_slowsMuscleGain_halfPercentAt120kg_flagsTheKcalCap() {
        // 0.5 % of 120 kg = 660 kcal a day, over the 500 kcal cap.
        XCTAssertTrue(phase(.lose, 50).slowsMuscleGain(atKg: 120, goalRaw: "recomp"))
    }

    func test_slowsMuscleGain_fatLossGoal_staysQuiet() {
        XCTAssertFalse(phase(.lose, 100).slowsMuscleGain(atKg: 80, goalRaw: "loseFat"))
    }

    func test_slowsMuscleGain_gaining_staysQuiet() {
        XCTAssertFalse(phase(.gain, 50).slowsMuscleGain(atKg: 120, goalRaw: "buildMuscle"))
    }

    func test_slowsMuscleGain_noWeight_usesTheRateOnly() {
        XCTAssertTrue(phase(.lose, 75).slowsMuscleGain(atKg: nil, goalRaw: "buildMuscle"))
        XCTAssertFalse(phase(.lose, 50).slowsMuscleGain(atKg: nil, goalRaw: "buildMuscle"))
    }

    func test_isSteepDeficit_fastCut_isSteep() {
        XCTAssertTrue(phase(.lose, 60).isSteepDeficit(atKg: 80))
    }

    func test_isSteepDeficit_bigBodyAtHalfPercent_isSteepOnKcal() {
        XCTAssertTrue(phase(.lose, 50).isSteepDeficit(atKg: 120))
    }

    func test_isSteepDeficit_gentleCutOrGaining_isNotSteep() {
        XCTAssertFalse(phase(.lose, 50).isSteepDeficit(atKg: 80))
        XCTAssertFalse(phase(.gain, 100).isSteepDeficit(atKg: 80))
    }

    // MARK: - Calories from the rate

    func test_recommendedTargets_losingHalfPercent_subtractsTheWeeklyDeficit() throws {
        // 0.5 % of 80 kg = 0.4 kg a week = 440 kcal a day.
        let result = try XCTUnwrap(targets(phase(.lose, 50)))
        XCTAssertEqual(Double(result.calories), 2060, accuracy: 9)
        XCTAssertEqual(result.proteinG, 176)
    }

    func test_recommendedTargets_gainingQuarterPercent_addsTheWeeklySurplus() throws {
        // 0.25 % of 80 kg = 0.2 kg a week = 220 kcal a day.
        let result = try XCTUnwrap(targets(phase(.gain, 25)))
        XCTAssertEqual(Double(result.calories), 2720, accuracy: 9)
        XCTAssertEqual(result.proteinG, 160)
    }

    func test_recommendedTargets_maintaining_holdsMaintenance() throws {
        let result = try XCTUnwrap(targets(phase(.maintain)))
        XCTAssertEqual(Double(result.calories), 2500, accuracy: 9)
        XCTAssertEqual(result.proteinG, 144)
    }

    func test_recommendedTargets_phaseOverridesTheGoal() throws {
        let gaining = try XCTUnwrap(
            NutritionMath.recommendedTargets(for: metrics, goalRaw: "loseFat", maintenanceKcal: 2500, phase: phase(.gain, 25))
        )
        XCTAssertGreaterThan(gaining.calories, 2500)
    }

    func test_recommendedTargets_steepLoss_stopsAtTheSafetyFloor() throws {
        // 1.5 % of 80 kg = 1.2 kg a week = 1,320 kcal a day, below the floor.
        let result = try XCTUnwrap(targets(phase(.lose, 150)))
        XCTAssertEqual(Double(result.calories), 1780, accuracy: 9)
    }

    func test_weeklyChangeKg_losing_isNegative() {
        XCTAssertEqual(phase(.lose, 50).weeklyChangeKg(atKg: 80), -0.4, accuracy: 0.0001)
        XCTAssertEqual(phase(.maintain).weeklyChangeKg(atKg: 80), 0)
    }

    // MARK: - Range

    func test_isRecommendedRate_insideRange_isTrue() {
        XCTAssertTrue(phase(.lose, 25).isRecommendedRate)
        XCTAssertTrue(phase(.lose, 100).isRecommendedRate)
        XCTAssertTrue(phase(.gain, 10).isRecommendedRate)
        XCTAssertTrue(phase(.gain, 50).isRecommendedRate)
        XCTAssertTrue(phase(.maintain).isRecommendedRate)
    }

    func test_isRecommendedRate_pastRange_warns() {
        XCTAssertFalse(phase(.lose, 125).isRecommendedRate)
        XCTAssertFalse(phase(.lose, 15).isRecommendedRate)
        XCTAssertFalse(phase(.gain, 75).isRecommendedRate)
    }

    func test_allowedRange_reachesPastTheRecommendedRange() {
        XCTAssertEqual(DietPhase.Direction.lose.allowedBasisPoints.upperBound, 150)
        XCTAssertEqual(DietPhase.Direction.gain.allowedBasisPoints.upperBound, 100)
    }

    // MARK: - Sync

    func test_storedProfile_roundTrip_keepsDietPhase() throws {
        var profile = UserProfile.fresh
        profile.dietPhase = phase(.lose, 75)

        XCTAssertEqual(try StoredProfile.make(from: profile).toUserProfile().dietPhase, phase(.lose, 75))
    }

    func test_storedProfile_blobWithoutDietPhase_decodesNil() throws {
        let stored = try StoredProfile.make(from: .fresh)
        stored.extensionData = Data(#"{"supplements":[]}"#.utf8)

        XCTAssertNil(try stored.toUserProfile().dietPhase)
    }

    func test_reconcile_keepsNewerDietPhase() {
        var primary = UserProfile.fresh
        primary.dietPhase = phase(.lose, 50)
        var other = UserProfile.fresh
        let newer = DietPhase(direction: .gain, weeklyBasisPoints: 25, updatedAt: now.addingTimeInterval(3600))
        other.dietPhase = newer

        XCTAssertEqual(ProfileMergeEngine.reconcile(primary, with: other).dietPhase, newer)
        XCTAssertEqual(ProfileMergeEngine.reconcile(other, with: primary).dietPhase, newer)
    }

    func test_rebasing_bothDevicesChangedPhase_keepsTheNewer() {
        var baseline = UserProfile.fresh
        baseline.dietPhase = phase(.maintain)
        var local = baseline
        local.dietPhase = DietPhase(direction: .lose, weeklyBasisPoints: 50, updatedAt: now.addingTimeInterval(60))
        var remote = baseline
        let newer = DietPhase(direction: .gain, weeklyBasisPoints: 25, updatedAt: now.addingTimeInterval(120))
        remote.dietPhase = newer

        XCTAssertEqual(ProfileMergeEngine.rebasing(local: local, baseline: baseline, remote: remote).dietPhase, newer)
    }

    func test_rebasing_newerRemotePhase_bringsItsTargets() {
        var baseline = UserProfile.fresh
        baseline.dietPhase = phase(.maintain)
        var local = baseline
        local.dietPhase = DietPhase(direction: .lose, weeklyBasisPoints: 50, updatedAt: now.addingTimeInterval(60))
        local.nutritionTargets = NutritionTargets(calories: 2_100, proteinG: 180, carbsG: 200, fatG: 65, fiberG: 30)
        var remote = baseline
        remote.dietPhase = DietPhase(direction: .gain, weeklyBasisPoints: 25, updatedAt: now.addingTimeInterval(120))
        let remoteTargets = NutritionTargets(calories: 2_900, proteinG: 180, carbsG: 360, fatG: 85, fiberG: 35)
        remote.nutritionTargets = remoteTargets

        XCTAssertEqual(ProfileMergeEngine.rebasing(local: local, baseline: baseline, remote: remote).nutritionTargets, remoteTargets)
    }

    func test_rebasing_olderRemotePhase_keepsTheLocalChange() {
        var baseline = UserProfile.fresh
        baseline.dietPhase = phase(.maintain)
        var local = baseline
        let newer = DietPhase(direction: .lose, weeklyBasisPoints: 50, updatedAt: now.addingTimeInterval(120))
        local.dietPhase = newer
        var remote = baseline
        remote.dietPhase = DietPhase(direction: .gain, weeklyBasisPoints: 25, updatedAt: now.addingTimeInterval(60))

        XCTAssertEqual(ProfileMergeEngine.rebasing(local: local, baseline: baseline, remote: remote).dietPhase, newer)
    }

    // MARK: - Check-in pace

    private func week(change: Double?, weighIns: Int = 4) -> WeeklyCheckIn.Weight {
        WeeklyCheckIn.Weight(currentKg: 80, changeKgPerWeek: change, weighInsThisWeek: weighIns, trend: [])
    }

    func test_pace_lossOnPlan_isOnTrack() {
        XCTAssertEqual(
            WeeklyCheckInEngine.pace(week(change: -0.35), phase: phase(.lose, 50), targetsAreCustom: false),
            .measured(.onTrack, plannedKgPerWeek: phase(.lose, 50).weeklyChangeKg(atKg: 80))
        )
    }

    func test_pace_losingFasterThanPlanned_isAhead() {
        let pace = WeeklyCheckInEngine.pace(week(change: -0.8), phase: phase(.lose, 50), targetsAreCustom: false)
        guard case .measured(let verdict, _) = pace else { return XCTFail("No measured pace: \(String(describing: pace))") }
        XCTAssertEqual(verdict, .ahead)
    }

    func test_pace_losingSlowerThanPlanned_isBehind() {
        let pace = WeeklyCheckInEngine.pace(week(change: -0.1), phase: phase(.lose, 50), targetsAreCustom: false)
        guard case .measured(let verdict, _) = pace else { return XCTFail("No measured pace: \(String(describing: pace))") }
        XCTAssertEqual(verdict, .behind)
    }

    func test_pace_gainingFasterThanPlanned_isAhead() {
        let pace = WeeklyCheckInEngine.pace(week(change: 0.5), phase: phase(.gain, 25), targetsAreCustom: false)
        guard case .measured(let verdict, _) = pace else { return XCTFail("No measured pace: \(String(describing: pace))") }
        XCTAssertEqual(verdict, .ahead)
    }

    func test_pace_maintainingButMoving_isDrifting() {
        let pace = WeeklyCheckInEngine.pace(week(change: 0.5), phase: phase(.maintain), targetsAreCustom: false)
        guard case .measured(let verdict, _) = pace else { return XCTFail("No measured pace: \(String(describing: pace))") }
        XCTAssertEqual(verdict, .drifting)
    }

    func test_pace_fewerThanThreeWeighIns_asksForMore() {
        XCTAssertEqual(
            WeeklyCheckInEngine.pace(week(change: -0.4, weighIns: 2), phase: phase(.lose, 50), targetsAreCustom: false),
            .weighInMore
        )
    }

    func test_pace_noWeighInLastWeek_asksForMore() {
        XCTAssertEqual(
            WeeklyCheckInEngine.pace(week(change: nil), phase: phase(.lose, 50), targetsAreCustom: false),
            .weighInMore
        )
    }

    func test_pace_handEditedTargets_saysCustomTargets() {
        XCTAssertEqual(
            WeeklyCheckInEngine.pace(week(change: -0.4, weighIns: 1), phase: phase(.lose, 50), targetsAreCustom: true),
            .customTargets
        )
    }

    func test_pace_trendStillSettling_isNil() {
        XCTAssertNil(
            WeeklyCheckInEngine.pace(week(change: -0.1), phase: phase(.lose, 50), targetsAreCustom: false, trendSettled: false)
        )
    }

    func test_pace_withoutPhase_isNil() {
        XCTAssertNil(WeeklyCheckInEngine.pace(week(change: -0.4), phase: nil, targetsAreCustom: false))
    }

    func test_build_weekOnPlan_reportsOnTrack() throws {
        // A steady 0.4 kg a week over four weeks: 0.5 % at 80 kg.
        let weights = [-27, -25, -23, -20, -18, -16, -13, -11, -9, -6, -4, -2]
            .map { weigh($0, 80 + 0.4 * Double(-$0 - 1) / 7) }
        let checkIn = try XCTUnwrap(build(weights: weights, phase: phase(.lose, 50)))
        guard case .measured(let verdict, _) = checkIn.pace else { return XCTFail("No measured pace") }
        XCTAssertEqual(verdict, .onTrack)
    }

    func test_build_underTwoWeeksOfWeighIns_givesNoPace() throws {
        // The trend seeds at day -13 and still lags the 0.4 kg drop.
        let weights = [-13, -11, -9].map { weigh($0, 80.4) } + [-6, -4, -2].map { weigh($0, 80.0) }
        let checkIn = try XCTUnwrap(build(weights: weights, phase: phase(.lose, 50)))
        XCTAssertNil(checkIn.pace)
    }

    func test_build_plannedSteepLoss_isNotLosingFast() throws {
        // A steady 0.9 kg a week at 80 kg is past the 1 % default but
        // within a 1.25 % plan.
        let weights = [-27, -25, -23, -20, -18, -16, -13, -11, -9, -6, -4, -2]
            .map { weigh($0, 80 + 0.9 * Double(-$0 - 1) / 7) }
        let unplanned = try XCTUnwrap(build(weights: weights, phase: nil))
        let planned = try XCTUnwrap(build(weights: weights, phase: phase(.lose, 125)))

        XCTAssertEqual(unplanned.suggestion, .losingFast(kcal: WeeklyCheckInEngine.adjustmentKcal))
        XCTAssertNotEqual(planned.suggestion, .losingFast(kcal: WeeklyCheckInEngine.adjustmentKcal))
    }

    private func build(weights: [WeightEntry], phase: DietPhase?) -> WeeklyCheckIn? {
        WeeklyCheckInEngine.build(
            weights: weights,
            consumption: [],
            targets: nil,
            goalRaw: "loseFat",
            dietPhase: phase,
            workoutDates: [],
            plannedWorkoutsPerWeek: nil,
            sleepHours: [],
            now: now,
            calendar: calendar
        )
    }
}
