import XCTest
@testable import Peptide

@MainActor
final class SkillPoseTests: XCTestCase {
    private var stepIDs: [String] {
        CalisthenicsLadder.all.flatMap(\.steps).map(\.exerciseID)
    }

    func test_everyLadderStep_hasAMotion() {
        for id in stepIDs {
            XCTAssertNotNil(SkillPose.motion(for: id), "\(id) has no figure")
            XCTAssertNotNil(SkillPose.pose(for: id), "\(id) has no still")
        }
    }

    func test_unknownExercise_hasNoPose() {
        XCTAssertNil(SkillPose.motion(for: "Barbell_Squat"))
    }

    func test_everyJointValue_isFiniteAndTheCameraShowsSomething() {
        for id in stepIDs {
            guard let motion = SkillPose.motion(for: id) else { continue }
            for pose in [motion.start, motion.end] {
                XCTAssertEqual(pose.joints.values.count, SkillPose.Joints.count, id)
                XCTAssertTrue(pose.joints.values.allSatisfy(\.isFinite), id)
                XCTAssertGreaterThan(pose.joints.cameraSpan, 0.5, id)
            }
        }
    }

    func test_everyOutline_isFiniteAndInsideTheCamera() {
        for id in stepIDs {
            guard let pose = SkillPose.pose(for: id) else { continue }
            let joints = pose.joints
            let half = joints.cameraSpan / 2
            let points = SkillFigureEngine.points(joints)
            for segment in SkillFigureEngine.segments(points) {
                for point in SkillFigureEngine.outline(segment) {
                    XCTAssertTrue(point.x.isFinite && point.y.isFinite, id)
                    XCTAssertLessThanOrEqual(abs(Double(point.x) - joints.cameraX), half, "\(id) leaves the frame")
                    XCTAssertLessThanOrEqual(abs(Double(point.y) - joints.cameraY), half, "\(id) leaves the frame")
                }
            }
        }
    }

    func test_frontLeverSteps_areDistinctAndHorizontal() {
        let ladder = CalisthenicsLadder.ladder(.frontLever)
        let poses = ladder.steps.compactMap { SkillPose.pose(for: $0.exerciseID) }
        XCTAssertEqual(poses.count, ladder.steps.count)
        for (index, pose) in poses.enumerated() {
            // Body flat under the bar, arms straight up to it.
            XCTAssertEqual(pose.joints.torso, 180, accuracy: 10)
            XCTAssertEqual(pose.joints.nearUpperArm, pose.joints.nearForearm, accuracy: 3)
            XCTAssertGreaterThan(pose.joints.nearUpperArm, 45)
            XCTAssertLessThan(pose.joints.nearUpperArm, 135)
            for other in poses[(index + 1)...] {
                XCTAssertNotEqual(legs(pose), legs(other), "Two front lever steps draw the same legs")
            }
        }
        // Tuck to full: the legs open from folded to straight out.
        XCTAssertGreaterThan(poses[0].joints.nearThigh, poses[1].joints.nearThigh)
        XCTAssertEqual(poses[4].joints.nearThigh, 0, accuracy: 5)
        XCTAssertEqual(poses[4].joints.farThigh, 0, accuracy: 5)
    }

    func test_animatableData_roundTrips() {
        guard let tuck = SkillPose.pose(for: "Tuck_Front_Lever"),
              let advanced = SkillPose.pose(for: "Advanced_Tuck_Front_Lever")
        else { return XCTFail("Missing front lever poses") }
        var figure = SkillPoseFigure(pose: tuck)
        XCTAssertEqual(figure.animatableData.values, tuck.joints.values)
        figure.animatableData = advanced.joints.vector
        XCTAssertEqual(figure.pose.joints, advanced.joints)
    }

    func test_vector_interpolatesHalfway() {
        guard let start = SkillPose.motion(for: "Pushups")?.start.joints,
              let end = SkillPose.motion(for: "Pushups")?.end.joints
        else { return XCTFail("Missing push-up") }
        var step = end.vector - start.vector
        step.scale(by: 0.5)
        let halfway = SkillPose.Joints((start.vector + step).values)
        XCTAssertEqual(halfway.rootY, (start.rootY + end.rootY) / 2, accuracy: 1e-9)
        XCTAssertEqual(halfway.nearUpperArm, (start.nearUpperArm + end.nearUpperArm) / 2, accuracy: 1e-9)
        XCTAssertEqual((SkillPoseVector.zero + start.vector).values, start.vector.values)
    }

    func test_loadedStep_carriesAPlate() {
        XCTAssertEqual(SkillPose.pose(for: "Parallel_Bar_Dip")?.carriesPlate, false)
        XCTAssertEqual(SkillPose.pose(for: "Parallel_Bar_Dip", loaded: true)?.carriesPlate, true)
        XCTAssertEqual(SkillPose.pose(for: "Weighted_Pull_Ups")?.carriesPlate, true)
    }

    func test_repExercises_moveAndHoldsBarelyDo() {
        for id in stepIDs {
            guard let motion = SkillPose.motion(for: id) else { continue }
            let travel = zip(motion.start.joints.values, motion.end.joints.values)
                .prefix(16)
                .map { abs($0 - $1) }
                .max() ?? 0
            if motion.isHold {
                XCTAssertLessThan(travel, 8, "\(id) is a hold but moves like a rep")
            } else {
                XCTAssertGreaterThan(travel, 15, "\(id) is a rep but barely moves")
            }
        }
    }

    func test_primaryMuscles_matchTheExerciseLibrary() async {
        await ExerciseLibrary.shared.load()
        for id in stepIDs {
            guard let pose = SkillPose.pose(for: id), let exercise = ExerciseLibrary.shared.lookup(id: id) else {
                XCTFail("\(id) missing")
                continue
            }
            let names = exercise.primaryMuscles.map { $0.replacingOccurrences(of: " back", with: "Back") }
            XCTAssertEqual(pose.primary.map(\.rawValue), names, id)
        }
    }

    func test_barSteps_hangWithoutAFloorAndFloorStepsKeepIt() {
        for id in ["Pullups", "Tuck_Front_Lever_Row", "Front_Lever"] {
            XCTAssertEqual(SkillPose.pose(for: id)?.isHanging, true, id)
        }
        for id in ["Pushups", "Inverted_Row", "Parallel_Bar_Dip", "L-Sit"] {
            XCTAssertEqual(SkillPose.pose(for: id)?.isHanging, false, id)
        }
    }

    func test_pullUpTop_putsTheChinOverTheBar() {
        guard let top = SkillPose.motion(for: "Pullups")?.end,
              case let .bar(_, _, height, _)? = top.props.first
        else { return XCTFail("Missing pull-up bar") }
        let head = SkillFigureEngine.points(top.joints).head
        XCTAssertGreaterThan(Double(head.y) - SkillFigureEngine.headRadius, height)
    }

    func test_dipBottom_dropsTheShoulderJustBelowTheElbow() {
        guard let bottom = SkillPose.motion(for: "Parallel_Bar_Dip")?.end else { return XCTFail("Missing dip") }
        let points = SkillFigureEngine.points(bottom.joints)
        let drop = Double(points.near.elbow.y - points.shoulder.y)
        XCTAssertGreaterThan(drop, 0)
        XCTAssertLessThan(drop, 0.06)
    }

    func test_holds_flagEveryPoseAsHeld() {
        for id in stepIDs {
            guard let motion = SkillPose.motion(for: id) else { continue }
            XCTAssertEqual(motion.start.isHold, motion.isHold, id)
            XCTAssertEqual(motion.end.isHold, motion.isHold, id)
        }
    }

    private func legs(_ pose: SkillPose) -> [Double] {
        let joints = pose.joints
        return [joints.nearThigh, joints.nearShin, joints.farThigh, joints.farShin].map { ($0 * 10).rounded() }
    }
}
