import Foundation

/// The same lift done with a bar or with a pair of free dumbbells, so the
/// workout can switch kit in one tap. Only true twins are listed: same
/// movement, same body position, same working muscle. A dumbbell lift
/// that several bar lifts point at goes back to the first bar lift listed
/// for it — the plain straight-bar version.
enum ExerciseKitVariantEngine {
    struct Pair: Hashable, Sendable {
        let bar: String
        let dumbbell: String
    }

    static let pairs: [Pair] = [
        // Chest
        Pair(bar: "Barbell_Bench_Press_-_Medium_Grip", dumbbell: "Dumbbell_Bench_Press"),
        Pair(bar: "Wide-Grip_Barbell_Bench_Press", dumbbell: "Dumbbell_Bench_Press"),
        Pair(bar: "Barbell_Incline_Bench_Press_-_Medium_Grip", dumbbell: "Incline_Dumbbell_Press"),
        Pair(bar: "Decline_Barbell_Bench_Press", dumbbell: "Decline_Dumbbell_Bench_Press"),
        Pair(bar: "Wide-Grip_Decline_Barbell_Bench_Press", dumbbell: "Decline_Dumbbell_Bench_Press"),
        Pair(bar: "Bent-Arm_Barbell_Pullover", dumbbell: "Bent-Arm_Dumbbell_Pullover"),
        // Shoulders
        Pair(bar: "Standing_Military_Press", dumbbell: "Standing_Dumbbell_Press"),
        Pair(bar: "Seated_Barbell_Military_Press", dumbbell: "Seated_Dumbbell_Press"),
        Pair(bar: "Barbell_Shoulder_Press", dumbbell: "Dumbbell_Shoulder_Press"),
        Pair(bar: "Upright_Barbell_Row", dumbbell: "Standing_Dumbbell_Upright_Row"),
        Pair(bar: "Barbell_Incline_Shoulder_Raise", dumbbell: "Dumbbell_Incline_Shoulder_Raise"),
        Pair(bar: "Standing_Front_Barbell_Raise_Over_Head", dumbbell: "Standing_Dumbbell_Straight-Arm_Front_Delt_Raise_Above_Head"),
        // Back
        Pair(bar: "Bent_Over_Barbell_Row", dumbbell: "Bent_Over_Two-Dumbbell_Row"),
        Pair(bar: "Barbell_Shrug", dumbbell: "Dumbbell_Shrug"),
        Pair(bar: "Barbell_Shrug_Behind_The_Back", dumbbell: "Dumbbell_Shrug"),
        Pair(bar: "Romanian_Deadlift", dumbbell: "Stiff-Legged_Dumbbell_Deadlift"),
        Pair(bar: "Stiff-Legged_Barbell_Deadlift", dumbbell: "Stiff-Legged_Dumbbell_Deadlift"),
        // Legs
        Pair(bar: "Barbell_Squat", dumbbell: "Dumbbell_Squat"),
        Pair(bar: "Barbell_Full_Squat", dumbbell: "Dumbbell_Squat"),
        Pair(bar: "Barbell_Squat_To_A_Bench", dumbbell: "Dumbbell_Squat_To_A_Bench"),
        Pair(bar: "Wide_Stance_Barbell_Squat", dumbbell: "Plie_Dumbbell_Squat"),
        Pair(bar: "Barbell_Lunge", dumbbell: "Dumbbell_Lunges"),
        Pair(bar: "Barbell_Walking_Lunge", dumbbell: "Dumbbell_Lunges"),
        Pair(bar: "Elevated_Back_Lunge", dumbbell: "Dumbbell_Rear_Lunge"),
        Pair(bar: "Barbell_Step_Ups", dumbbell: "Dumbbell_Step_Ups"),
        Pair(bar: "Standing_Barbell_Calf_Raise", dumbbell: "Standing_Dumbbell_Calf_Raise"),
        Pair(bar: "Barbell_Seated_Calf_Raise", dumbbell: "Dumbbell_Seated_One-Leg_Calf_Raise"),
        // Arms
        Pair(bar: "Barbell_Curl", dumbbell: "Dumbbell_Bicep_Curl"),
        Pair(bar: "EZ-Bar_Curl", dumbbell: "Dumbbell_Bicep_Curl"),
        Pair(bar: "Wide-Grip_Standing_Barbell_Curl", dumbbell: "Dumbbell_Bicep_Curl"),
        Pair(bar: "Close-Grip_Standing_Barbell_Curl", dumbbell: "Dumbbell_Bicep_Curl"),
        Pair(bar: "Preacher_Curl", dumbbell: "Two-Arm_Dumbbell_Preacher_Curl"),
        Pair(bar: "Reverse_Barbell_Curl", dumbbell: "Standing_Dumbbell_Reverse_Curl"),
        Pair(bar: "Barbell_Curls_Lying_Against_An_Incline", dumbbell: "Dumbbell_Prone_Incline_Curl"),
        Pair(bar: "Seated_Close-Grip_Concentration_Barbell_Curl", dumbbell: "Concentration_Curls"),
        Pair(bar: "Standing_Overhead_Barbell_Triceps_Extension", dumbbell: "Standing_Dumbbell_Triceps_Extension"),
        Pair(bar: "Lying_Close-Grip_Barbell_Triceps_Extension_Behind_The_Head", dumbbell: "Lying_Dumbbell_Tricep_Extension"),
        Pair(bar: "EZ-Bar_Skullcrusher", dumbbell: "Lying_Dumbbell_Tricep_Extension"),
        Pair(bar: "Decline_EZ_Bar_Triceps_Extension", dumbbell: "Decline_Dumbbell_Triceps_Extension"),
        // Forearms
        Pair(bar: "Palms-Up_Barbell_Wrist_Curl_Over_A_Bench", dumbbell: "Palms-Up_Dumbbell_Wrist_Curl_Over_A_Bench"),
        Pair(bar: "Palms-Down_Wrist_Curl_Over_A_Bench", dumbbell: "Palms-Down_Dumbbell_Wrist_Curl_Over_A_Bench"),
        Pair(bar: "Seated_Palm-Up_Barbell_Wrist_Curl", dumbbell: "Seated_Dumbbell_Palms-Up_Wrist_Curl"),
        Pair(bar: "Seated_Palms-Down_Barbell_Wrist_Curl", dumbbell: "Seated_Dumbbell_Palms-Down_Wrist_Curl"),
        // Core and power
        Pair(bar: "Barbell_Side_Bend", dumbbell: "Dumbbell_Side_Bend"),
        Pair(bar: "Power_Clean", dumbbell: "Dumbbell_Clean"),
    ]

    private static let dumbbellForBar: [String: String] = Dictionary(
        pairs.map { ($0.bar, $0.dumbbell) }, uniquingKeysWith: { first, _ in first }
    )
    private static let barForDumbbell: [String: String] = Dictionary(
        pairs.map { ($0.dumbbell, $0.bar) }, uniquingKeysWith: { first, _ in first }
    )

    /// The other-kit twin of `exerciseID`: the dumbbell version of a bar
    /// lift, or the bar version of a dumbbell lift. Nil when it has none.
    static func counterpart(of exerciseID: String) -> String? {
        dumbbellForBar[exerciseID] ?? barForDumbbell[exerciseID]
    }

    /// True when `a` and `b` are listed as a pair, either way round.
    static func areTwins(_ a: String, _ b: String) -> Bool {
        dumbbellForBar[a] == b || dumbbellForBar[b] == a
    }

    /// True for the dumbbell side of a pair.
    static func isDumbbellSide(_ exerciseID: String) -> Bool {
        barForDumbbell[exerciseID] != nil
    }

    /// A one-tap kit switch for a planned exercise: the bar the pair uses,
    /// which side is on now, and the twin that goes in.
    struct Switch: Hashable, Sendable {
        let bar: EquipmentKind
        let isOnDumbbells: Bool
        let target: Exercise
    }

    /// The switch for `exerciseID` in a plan that already holds `taken`.
    /// Nil without a listed twin, when the twin is already planned, so one
    /// lift never shows up twice, or when `allows` (the user's kit) rules
    /// the twin out.
    static func kitSwitch(
        for exerciseID: String, taken: Set<String>, lookup: (String) -> Exercise?,
        allows: (Exercise) -> Bool = { _ in true }
    ) -> Switch? {
        guard let id = counterpart(of: exerciseID), !taken.contains(id),
              let current = lookup(exerciseID), let target = lookup(id), allows(target) else { return nil }
        let isOnDumbbells = current.equipmentKind == .dumbbell
        let bar = isOnDumbbells ? target.equipmentKind : current.equipmentKind
        let dumbbells = isOnDumbbells ? current.equipmentKind : target.equipmentKind
        guard bar.bar != nil, dumbbells == .dumbbell else { return nil }
        return Switch(bar: bar, isOnDumbbells: isOnDumbbells, target: target)
    }
}
