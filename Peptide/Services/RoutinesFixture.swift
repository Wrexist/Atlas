#if DEBUG
import Foundation

/// Screenshot runs only. Fills an empty routine library with a spread of
/// routines (full body, one muscle, a split day, abs) so the list's body
/// figures can be checked side by side. Held in memory, never saved.
enum RoutinesFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--routines-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    static func routines() -> [Routine] {
        let starters = RoutineTemplate.starters
        let fromTemplates = ["full-body", "push-day", "pull-day", "lower-body"].compactMap { id in
            starters.first { $0.id == id }.map { Routine(name: $0.name, exercises: $0.makeExercises()) }
        }
        return fromTemplates + [
            routine("Axlar", ["Standing_Military_Press", "Seated_Side_Lateral_Raise", "Front_Dumbbell_Raise", "Reverse_Flyes"]),
            routine("Mage", ["Reverse_Crunch", "Crunches", "Russian_Twist", "Plank"]),
        ]
    }

    private static func routine(_ name: String, _ ids: [String]) -> Routine {
        Routine(name: name, exercises: ids.enumerated().map { index, id in
            RoutineExercise(exerciseID: id, index: index, targetSets: 3, targetReps: 12)
        })
    }
}
#endif
