import Foundation

// Generated from the pose prototype (tools/skillpose, outside the repo),
// which drew every entry to a contact sheet before it was ported. Each
// joint list is in `SkillPose.Joints.values` order: root, torso, neck, near arm,
// far arm, near leg, far leg, limb scales, far hip offset, camera.
extension SkillPose {
    static func table(_ exerciseID: String) -> Motion? {
        switch exerciseID {
        case "Negative_Pull-Up":
            return Motion(
                start: Joints([-0.024, 1.043, 100.0, 88.0, -71.2, 76.3, 76.3, -72.1, 77.4, 77.4, -100.0, -112.0, -70.0, -94.0, -106.0, -74.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.003, 0.807, 1.590]),
                end: Joints([0.073, 0.724, 84.0, 80.0, 104.0, 104.0, 104.0, 106.0, 106.0, 106.0, -94.0, -102.0, -62.0, -90.0, -98.0, -66.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.003, 0.807, 1.590]),
                isHold: false,
                props: [.bar(from: -0.200, to: 0.240, height: 1.360, fromCeiling: true)],
                primary: [.lats],
                secondary: [.biceps, .middleBack],
                carriesPlate: false
            )
        case "Pullups":
            return Motion(
                start: Joints([0.073, 0.724, 84.0, 80.0, 104.0, 104.0, 104.0, 106.0, 106.0, 106.0, -94.0, -102.0, -62.0, -90.0, -98.0, -66.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.003, 0.807, 1.590]),
                end: Joints([-0.024, 1.043, 100.0, 88.0, -71.2, 76.3, 76.3, -72.1, 77.4, 77.4, -100.0, -112.0, -70.0, -94.0, -106.0, -74.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.003, 0.807, 1.590]),
                isHold: false,
                props: [.bar(from: -0.200, to: 0.240, height: 1.360, fromCeiling: true)],
                primary: [.lats],
                secondary: [.biceps, .middleBack],
                carriesPlate: false
            )
        case "Chest-To-Bar_Pull-Up":
            return Motion(
                start: Joints([0.073, 0.724, 84.0, 80.0, 104.0, 104.0, 104.0, 106.0, 106.0, 106.0, -94.0, -102.0, -62.0, -90.0, -98.0, -66.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.003, 0.807, 1.590]),
                end: Joints([0.041, 1.102, 116.0, 94.0, 273.5, 56.7, 56.7, 271.5, 56.9, 56.9, -100.0, -112.0, -70.0, -94.0, -106.0, -74.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.003, 0.807, 1.590]),
                isHold: false,
                props: [.bar(from: -0.200, to: 0.240, height: 1.360, fromCeiling: true)],
                primary: [.lats],
                secondary: [.biceps, .middleBack],
                carriesPlate: false
            )
        case "Weighted_Pull_Ups":
            return Motion(
                start: Joints([0.073, 0.724, 84.0, 80.0, 104.0, 104.0, 104.0, 106.0, 106.0, 106.0, -94.0, -102.0, -62.0, -90.0, -98.0, -66.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.003, 0.807, 1.590]),
                end: Joints([-0.024, 1.043, 100.0, 88.0, -71.2, 76.3, 76.3, -72.1, 77.4, 77.4, -100.0, -112.0, -70.0, -94.0, -106.0, -74.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.003, 0.807, 1.590]),
                isHold: false,
                props: [.bar(from: -0.200, to: 0.240, height: 1.360, fromCeiling: true)],
                primary: [.lats],
                secondary: [.biceps, .middleBack],
                carriesPlate: true
            )
        case "Incline_Inverted_Row":
            return Motion(
                start: Joints([-0.053, 0.306, 150.0, 142.0, 90.0, 90.0, 90.0, 92.0, 92.0, 92.0, -30.0, -30.0, 54.0, -29.0, -29.0, 52.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.116, 0.554, 1.453]),
                end: Joints([0.002, 0.375, 139.8, 131.8, 156.7, 69.1, 69.1, 157.5, 70.8, 70.8, -40.2, -40.2, 43.8, -39.2, -39.2, 41.8, 1.000, 1.000, 1.000, 0.000, 0.000, -0.116, 0.554, 1.453]),
                isHold: false,
                props: [.bar(from: -0.533, to: -0.243, height: 0.804, fromCeiling: false)],
                primary: [.middleBack],
                secondary: [.biceps, .lats],
                carriesPlate: false
            )
        case "Inverted_Row":
            return Motion(
                start: Joints([-0.080, 0.165, 168.0, 160.0, 90.0, 90.0, 90.0, 92.0, 92.0, 92.0, -12.0, -12.0, 72.0, -11.0, -11.0, 70.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.116, 0.554, 1.453]),
                end: Joints([-0.034, 0.274, 154.4, 146.4, 174.6, 58.5, 58.5, 175.7, 60.6, 60.6, -25.6, -25.6, 58.4, -24.6, -24.6, 56.4, 1.000, 1.000, 1.000, 0.000, 0.000, -0.116, 0.554, 1.453]),
                isHold: false,
                props: [.bar(from: -0.593, to: -0.303, height: 0.575, fromCeiling: false)],
                primary: [.middleBack],
                secondary: [.lats],
                carriesPlate: false
            )
        case "Feet-Elevated_Inverted_Row":
            return Motion(
                start: Joints([-0.099, 0.245, 182.0, 174.0, 90.0, 90.0, 90.0, 92.0, 92.0, 92.0, 2.0, 2.0, 86.0, 3.0, 3.0, 84.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.116, 0.554, 1.453]),
                end: Joints([-0.076, 0.377, 166.6, 158.6, 176.0, 42.9, 42.9, 178.1, 45.5, 45.5, -13.4, -13.4, 70.6, -12.4, -12.4, 68.6, 1.000, 1.000, 1.000, 0.000, 0.000, -0.116, 0.554, 1.453]),
                isHold: false,
                props: [.bar(from: -0.619, to: -0.329, height: 0.582, fromCeiling: false), .box(from: 0.300, to: 0.560, height: 0.200)],
                primary: [.middleBack],
                secondary: [.biceps, .lats],
                carriesPlate: false
            )
        case "Archer_Inverted_Row":
            return Motion(
                start: Joints([-0.080, 0.165, 168.0, 160.0, 90.0, 90.0, 90.0, 92.6, 92.6, 92.6, -12.0, -12.0, 72.0, -11.0, -11.0, 70.0, 1.000, 1.000, 0.960, 0.000, 0.000, -0.116, 0.554, 1.453]),
                end: Joints([-0.034, 0.274, 154.4, 146.4, 174.6, 58.5, 58.5, 149.3, 149.3, 149.3, -25.6, -25.6, 58.4, -24.6, -24.6, 56.4, 1.000, 1.000, 0.960, 0.000, 0.000, -0.116, 0.554, 1.453]),
                isHold: false,
                props: [.bar(from: -0.793, to: -0.303, height: 0.575, fromCeiling: false)],
                primary: [.middleBack],
                secondary: [.biceps, .lats],
                carriesPlate: false
            )
        case "Tuck_Front_Lever_Row":
            return Motion(
                start: Joints([0.040, 0.638, 180.0, 174.0, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, 134.0, -26.0, -10.0, 130.0, -30.0, -10.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.116, 0.554, 1.453]),
                end: Joints([-0.165, 0.895, 180.0, 174.0, -21.2, 52.5, 52.5, -22.5, 54.3, 54.3, 134.0, -26.0, -10.0, 130.0, -30.0, -10.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.116, 0.554, 1.453]),
                isHold: false,
                props: [.bar(from: -0.420, to: 0.060, height: 0.980, fromCeiling: true)],
                primary: [.lats],
                secondary: [.middleBack, .biceps, .abdominals],
                carriesPlate: false
            )
        case "Dip_Support_Hold":
            return Motion(
                start: Joints([-0.037, 0.705, 84.0, 88.0, -89.0, -89.0, 4.0, -90.0, -90.0, 4.0, -104.0, -158.0, -128.0, -100.0, -154.0, -126.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.084, 0.588, 1.395]),
                end: Joints([-0.037, 0.711, 82.0, 86.0, -89.0, -89.0, 4.0, -90.0, -90.0, 4.0, -104.0, -158.0, -128.0, -100.0, -154.0, -126.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.084, 0.588, 1.395]),
                isHold: true,
                props: [.dipBars(from: -0.360, to: 0.300, height: 0.660)],
                primary: [.triceps],
                secondary: [.chest, .shoulders],
                carriesPlate: false
            )
        case "Negative_Dip":
            return Motion(
                start: Joints([-0.037, 0.705, 84.0, 88.0, -89.0, -89.0, 4.0, -90.0, -90.0, 4.0, -104.0, -158.0, -128.0, -100.0, -154.0, -126.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.084, 0.588, 1.395]),
                end: Joints([-0.011, 0.560, 58.0, 72.0, -188.0, -84.0, 4.0, -187.0, -85.0, 4.0, -110.0, -158.0, -128.0, -106.0, -154.0, -126.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.084, 0.588, 1.395]),
                isHold: false,
                props: [.dipBars(from: -0.360, to: 0.300, height: 0.660)],
                primary: [.triceps],
                secondary: [.chest, .shoulders],
                carriesPlate: false
            )
        case "Parallel_Bar_Dip":
            return Motion(
                start: Joints([-0.037, 0.705, 84.0, 88.0, -89.0, -89.0, 4.0, -90.0, -90.0, 4.0, -104.0, -158.0, -128.0, -100.0, -154.0, -126.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.084, 0.588, 1.395]),
                end: Joints([-0.011, 0.560, 58.0, 72.0, -188.0, -84.0, 4.0, -187.0, -85.0, 4.0, -110.0, -158.0, -128.0, -106.0, -154.0, -126.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.084, 0.588, 1.395]),
                isHold: false,
                props: [.dipBars(from: -0.360, to: 0.300, height: 0.660)],
                primary: [.triceps],
                secondary: [.chest, .shoulders],
                carriesPlate: false
            )
        case "Incline_Push-Up":
            return Motion(
                start: Joints([0.038, 0.585, 20.0, 24.0, -100.6, -77.9, 0.0, -102.0, -79.6, 0.0, 200.0, 200.0, -95.0, 200.5, 200.5, -98.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.137, 0.373, 1.524]),
                end: Joints([0.078, 0.401, 20.0, 24.0, -166.3, -33.9, 0.0, -169.3, -38.1, 0.0, 200.0, 200.0, -95.0, 200.5, 200.5, -98.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.137, 0.373, 1.524]),
                isHold: false,
                props: [.box(from: 0.180, to: 0.520, height: 0.360)],
                primary: [.chest],
                secondary: [.shoulders, .triceps],
                carriesPlate: false
            )
        case "Pushups":
            return Motion(
                start: Joints([0.070, 0.250, 15.1, 19.1, -100.6, -77.9, 0.0, -102.0, -79.6, 0.0, 195.1, 195.1, -100.0, 195.6, 195.6, -103.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.137, 0.373, 1.524]),
                end: Joints([0.100, 0.132, 2.2, 6.2, -166.3, -33.9, 0.0, -169.3, -38.1, 0.0, 182.2, 182.2, -112.8, 182.7, 182.7, -115.8, 1.000, 1.000, 1.000, 0.000, 0.000, 0.137, 0.373, 1.524]),
                isHold: false,
                props: [],
                primary: [.chest],
                secondary: [.shoulders, .triceps],
                carriesPlate: false
            )
        case "Diamond_Push-Up":
            return Motion(
                start: Joints([0.084, 0.244, 14.4, 18.4, -114.9, -92.2, 180.0, -114.3, -96.0, 0.0, 194.3, 194.3, -100.7, 194.8, 194.8, -103.7, 1.000, 1.000, 1.000, 0.000, 0.000, 0.137, 0.373, 1.524]),
                end: Joints([0.100, 0.132, 2.2, 6.2, -183.4, -63.5, 180.0, -184.7, -67.1, 0.0, 182.2, 182.2, -112.8, 182.7, 182.7, -115.8, 1.000, 1.000, 1.000, 0.000, 0.000, 0.137, 0.373, 1.524]),
                isHold: false,
                props: [],
                primary: [.triceps],
                secondary: [.chest, .shoulders],
                carriesPlate: false
            )
        case "Archer_Push-Up":
            return Motion(
                start: Joints([0.010, 0.250, 15.1, 19.1, -100.6, -77.9, 0.0, -51.7, -51.7, 0.0, 195.1, 195.1, -100.0, 195.6, 195.6, -103.0, 1.000, 1.000, 1.250, 0.000, 0.000, 0.137, 0.373, 1.524]),
                end: Joints([0.040, 0.132, 2.2, 6.2, -166.3, -33.9, 0.0, -18.0, -18.0, 0.0, 182.2, 182.2, -112.8, 182.7, 182.7, -115.8, 1.000, 1.000, 1.250, 0.000, 0.000, 0.137, 0.373, 1.524]),
                isHold: false,
                props: [],
                primary: [.chest],
                secondary: [.triceps, .shoulders],
                carriesPlate: false
            )
        case "Pseudo_Planche_Push-Up":
            return Motion(
                start: Joints([0.096, 0.217, 11.3, 15.3, -134.6, -111.9, 180.0, -130.4, -119.3, 180.0, 191.3, 191.3, -103.7, 191.8, 191.8, -106.7, 1.000, 1.000, 1.000, 0.000, 0.000, 0.137, 0.373, 1.524]),
                end: Joints([0.120, 0.132, 2.2, 6.2, -187.1, -104.5, 180.0, -186.3, -107.7, 180.0, 182.2, 182.2, -112.8, 182.7, 182.7, -115.8, 1.000, 1.000, 1.000, 0.000, 0.000, 0.137, 0.373, 1.524]),
                isHold: false,
                props: [],
                primary: [.shoulders],
                secondary: [.chest, .triceps],
                carriesPlate: false
            )
        case "Assisted_Pistol_Squat":
            return Motion(
                start: Joints([-0.039, 0.476, 82.8, 84.3, -75.9, -5.0, -5.0, -74.4, 13.6, 13.6, -60.4, -114.5, 0.0, -3.1, -3.1, 56.9, 1.000, 1.000, 1.000, 0.000, 0.000, 0.188, 0.463, 1.356]),
                end: Joints([-0.150, 0.170, 42.0, 52.0, -85.3, 43.0, 43.0, -63.3, 66.5, 66.5, 23.0, -113.0, 0.0, 2.0, 2.0, 62.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.188, 0.463, 1.356]),
                isHold: false,
                props: [.pole(x: 0.220)],
                primary: [.quadriceps],
                secondary: [.glutes, .hamstrings],
                carriesPlate: false
            )
        case "Partial_Pistol_Squat":
            return Motion(
                start: Joints([-0.036, 0.487, 84.2, 85.4, -13.7, 15.6, 0.0, -17.3, 24.0, 0.0, -63.8, -112.2, 0.0, -3.3, -3.3, 56.7, 1.000, 1.000, 1.000, 0.000, 0.000, 0.188, 0.463, 1.356]),
                end: Joints([-0.091, 0.332, 63.6, 69.1, -13.7, 15.6, 0.0, -17.3, 24.0, 0.0, -24.1, -128.4, 0.0, -0.7, -0.7, 59.3, 1.000, 1.000, 1.000, 0.000, 0.000, 0.188, 0.463, 1.356]),
                isHold: false,
                props: [],
                primary: [.quadriceps],
                secondary: [.glutes, .hamstrings],
                carriesPlate: false
            )
        case "Pistol_Squat":
            return Motion(
                start: Joints([-0.036, 0.487, 84.2, 85.4, -13.7, 15.6, 0.0, -17.3, 24.0, 0.0, -63.8, -112.2, 0.0, -3.3, -3.3, 56.7, 1.000, 1.000, 1.000, 0.000, 0.000, 0.188, 0.463, 1.356]),
                end: Joints([-0.150, 0.170, 42.0, 52.0, -13.7, 15.6, 0.0, -17.3, 24.0, 0.0, 23.0, -113.0, 0.0, 2.0, 2.0, 62.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.188, 0.463, 1.356]),
                isHold: false,
                props: [],
                primary: [.quadriceps],
                secondary: [.glutes, .hamstrings],
                carriesPlate: false
            )
        case "Nordic_Curl_Negative":
            return Motion(
                start: Joints([-0.111, 0.303, 88.0, 90.0, -82.0, 48.9, 58.0, -85.0, 49.7, 58.0, 268.0, 180.0, 192.0, 268.0, 180.0, 190.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.040, 0.360, 1.390]),
                end: Joints([0.107, 0.150, 22.0, 24.0, -44.7, -96.9, 0.0, -45.3, -100.3, 0.0, 202.0, 180.0, 192.0, 202.0, 180.0, 190.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.040, 0.360, 1.390]),
                isHold: false,
                props: [.pad(from: -0.440, to: 0.100, height: 0.020), .roller(x: -0.375, y: 0.115)],
                primary: [.hamstrings],
                secondary: [.glutes, .calves],
                carriesPlate: false
            )
        case "Nordic_Curl":
            return Motion(
                start: Joints([-0.111, 0.303, 88.0, 90.0, -82.0, 48.9, 58.0, -85.0, 49.7, 58.0, 268.0, 180.0, 192.0, 268.0, 180.0, 190.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.040, 0.360, 1.390]),
                end: Joints([0.068, 0.215, 40.0, 42.0, -130.0, 0.9, 10.0, -133.0, 1.7, 10.0, 220.0, 180.0, 192.0, 220.0, 180.0, 190.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.040, 0.360, 1.390]),
                isHold: false,
                props: [.pad(from: -0.440, to: 0.100, height: 0.020), .roller(x: -0.375, y: 0.115)],
                primary: [.hamstrings],
                secondary: [.glutes, .calves],
                carriesPlate: false
            )
        case "Tuck_Hollow_Hold":
            return Motion(
                start: Joints([0.050, 0.085, 153.0, 123.0, -4.3, -2.8, -2.8, -6.0, -4.4, -4.4, 80.0, -6.0, 12.0, 76.0, -10.0, 8.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.103, 0.195, 1.441]),
                end: Joints([0.050, 0.085, 151.0, 121.0, -6.3, -4.8, -4.8, -8.0, -6.4, -6.4, 80.0, -6.0, 12.0, 76.0, -10.0, 8.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.103, 0.195, 1.441]),
                isHold: true,
                props: [],
                primary: [.abdominals],
                secondary: [],
                carriesPlate: false
            )
        case "Hollow_Body_Hold":
            return Motion(
                start: Joints([-0.050, 0.085, 160.0, 130.0, 166.0, 166.0, 166.0, 168.0, 168.0, 168.0, 14.0, 14.0, 54.0, 15.5, 15.5, 52.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.103, 0.195, 1.441]),
                end: Joints([-0.050, 0.085, 158.0, 128.0, 164.0, 164.0, 164.0, 166.0, 166.0, 166.0, 16.0, 16.0, 56.0, 17.5, 17.5, 54.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.103, 0.195, 1.441]),
                isHold: true,
                props: [],
                primary: [.abdominals],
                secondary: [],
                carriesPlate: false
            )
        case "Chest-To-Wall_Handstand":
            return Motion(
                start: Joints([-0.120, 0.635, -90.0, -104.0, -84.5, -84.5, 180.0, -85.0, -85.0, 180.0, 96.0, 97.0, 118.0, 96.5, 97.5, 116.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.087, 0.632, 1.443]),
                end: Joints([-0.120, 0.639, -89.2, -104.0, -84.5, -84.5, 180.0, -85.0, -85.0, 180.0, 97.2, 98.2, 118.0, 97.7, 98.7, 116.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.087, 0.632, 1.443]),
                isHold: true,
                props: [.wall(x: -0.200)],
                primary: [.shoulders],
                secondary: [.triceps, .abdominals],
                carriesPlate: false
            )
        case "Freestanding_Handstand":
            return Motion(
                start: Joints([0.009, 0.636, -91.5, -105.5, -90.5, -90.0, 180.0, -91.5, -91.0, 180.0, 87.8, 87.0, 109.0, 87.8, 87.0, 107.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.087, 0.632, 1.443]),
                end: Joints([-0.009, 0.636, -88.5, -102.5, -89.5, -90.0, 180.0, -90.5, -91.0, 180.0, 92.2, 93.0, 115.0, 92.2, 93.0, 113.0, 1.000, 1.000, 1.000, 0.000, 0.000, -0.087, 0.632, 1.443]),
                isHold: true,
                props: [],
                primary: [.shoulders],
                secondary: [.triceps, .abdominals],
                carriesPlate: false
            )
        case "Tuck_L-Sit":
            return Motion(
                start: Joints([-0.042, 0.202, 82.0, 88.0, -80.3, -101.0, 0.0, -80.4, -103.0, 0.0, 66.0, -128.0, -90.0, 66.0, -128.0, -90.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.217, 0.334, 1.317]),
                end: Joints([-0.057, 0.205, 79.0, 85.0, -80.3, -101.0, 0.0, -80.4, -103.0, 0.0, 66.0, -128.0, -90.0, 66.0, -128.0, -90.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.217, 0.334, 1.317]),
                isHold: true,
                props: [.parallettes(from: -0.100, to: 0.140, height: 0.170)],
                primary: [.abdominals],
                secondary: [.triceps, .quadriceps],
                carriesPlate: false
            )
        case "One-Leg_L-Sit":
            return Motion(
                start: Joints([-0.042, 0.202, 82.0, 88.0, -80.3, -101.0, 0.0, -80.4, -103.0, 0.0, 62.0, -124.0, -90.0, -1.0, -1.0, 30.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.217, 0.334, 1.317]),
                end: Joints([-0.057, 0.205, 79.0, 85.0, -80.3, -101.0, 0.0, -80.4, -103.0, 0.0, 62.0, -124.0, -90.0, -4.0, -4.0, 30.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.217, 0.334, 1.317]),
                isHold: true,
                props: [.parallettes(from: -0.100, to: 0.140, height: 0.170)],
                primary: [.abdominals],
                secondary: [.triceps, .quadriceps],
                carriesPlate: false
            )
        case "L-Sit":
            return Motion(
                start: Joints([-0.042, 0.202, 82.0, 88.0, -80.3, -101.0, 0.0, -80.4, -103.0, 0.0, -1.0, -1.0, 30.0, -1.0, -1.0, 30.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.217, 0.334, 1.317]),
                end: Joints([-0.057, 0.205, 79.0, 85.0, -80.3, -101.0, 0.0, -80.4, -103.0, 0.0, -4.0, -4.0, 30.0, -4.0, -4.0, 30.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.217, 0.334, 1.317]),
                isHold: true,
                props: [.parallettes(from: -0.100, to: 0.140, height: 0.170)],
                primary: [.abdominals],
                secondary: [.triceps, .quadriceps],
                carriesPlate: false
            )
        case "Straddle_L-Sit":
            return Motion(
                start: Joints([-0.042, 0.202, 82.0, 88.0, -80.3, -101.0, 0.0, -80.4, -103.0, 0.0, -10.0, -10.0, 20.0, 13.0, 13.0, 43.0, 0.860, 0.860, 1.000, 0.000, 0.020, 0.217, 0.334, 1.317]),
                end: Joints([-0.057, 0.205, 79.0, 85.0, -80.3, -101.0, 0.0, -80.4, -103.0, 0.0, -13.0, -13.0, 20.0, 10.0, 10.0, 43.0, 0.860, 0.860, 1.000, 0.000, 0.020, 0.217, 0.334, 1.317]),
                isHold: true,
                props: [.parallettes(from: -0.100, to: 0.140, height: 0.170)],
                primary: [.abdominals],
                secondary: [.triceps, .quadriceps],
                carriesPlate: false
            )
        case "Tuck_Front_Lever":
            return Motion(
                start: Joints([0.040, 0.958, 180.0, 174.0, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, 134.0, -26.0, -10.0, 130.0, -30.0, -10.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.136, 1.085, 1.386]),
                end: Joints([0.040, 0.945, 177.5, 171.5, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, 134.0, -26.0, -10.0, 130.0, -30.0, -10.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.136, 1.085, 1.386]),
                isHold: true,
                props: [.bar(from: -0.420, to: 0.060, height: 1.300, fromCeiling: true)],
                primary: [.lats],
                secondary: [.abdominals, .middleBack, .biceps],
                carriesPlate: false
            )
        case "Advanced_Tuck_Front_Lever":
            return Motion(
                start: Joints([0.040, 0.958, 180.0, 174.0, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, 92.0, 2.0, 10.0, 90.0, 0.0, 10.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.136, 1.085, 1.386]),
                end: Joints([0.040, 0.945, 177.5, 171.5, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, 92.0, 2.0, 10.0, 90.0, 0.0, 10.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.136, 1.085, 1.386]),
                isHold: true,
                props: [.bar(from: -0.420, to: 0.060, height: 1.300, fromCeiling: true)],
                primary: [.lats],
                secondary: [.abdominals, .middleBack, .biceps],
                carriesPlate: false
            )
        case "One-Leg_Front_Lever":
            return Motion(
                start: Joints([0.040, 0.958, 180.0, 174.0, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, 92.0, 2.0, 10.0, 0.6, 0.6, 0.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.136, 1.085, 1.386]),
                end: Joints([0.040, 0.945, 177.5, 171.5, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, 92.0, 2.0, 10.0, 1.9, 1.9, 0.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.136, 1.085, 1.386]),
                isHold: true,
                props: [.bar(from: -0.420, to: 0.060, height: 1.300, fromCeiling: true)],
                primary: [.lats],
                secondary: [.abdominals, .middleBack, .biceps],
                carriesPlate: false
            )
        case "Straddle_Front_Lever":
            return Motion(
                start: Joints([0.040, 0.958, 180.0, 174.0, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, -11.0, -11.0, -11.0, 13.0, 13.0, 13.0, 0.860, 0.860, 1.000, 0.000, 0.015, 0.136, 1.085, 1.386]),
                end: Joints([0.040, 0.945, 177.5, 171.5, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, -11.0, -11.0, -11.0, 13.0, 13.0, 13.0, 0.860, 0.860, 1.000, 0.000, 0.015, 0.136, 1.085, 1.386]),
                isHold: true,
                props: [.bar(from: -0.420, to: 0.060, height: 1.300, fromCeiling: true)],
                primary: [.lats],
                secondary: [.abdominals, .middleBack, .biceps],
                carriesPlate: false
            )
        case "Front_Lever":
            return Motion(
                start: Joints([0.040, 0.958, 180.0, 174.0, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, 0.0, 0.0, 0.0, 0.6, 0.6, 0.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.136, 1.085, 1.386]),
                end: Joints([0.040, 0.945, 177.5, 171.5, 78.1, 79.7, 89.7, 78.6, 81.2, 91.2, 1.2, 1.2, 0.0, 1.9, 1.9, 0.0, 1.000, 1.000, 1.000, 0.000, 0.000, 0.136, 1.085, 1.386]),
                isHold: true,
                props: [.bar(from: -0.420, to: 0.060, height: 1.300, fromCeiling: true)],
                primary: [.lats],
                secondary: [.abdominals, .middleBack, .biceps],
                carriesPlate: false
            )
        default:
            return nil
        }
    }
}
