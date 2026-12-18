import Foundation

/// Working sets per muscle this calendar week (Monday start), held against
/// the weekly hypertrophy band the session builder already plans toward
/// (`MuscleVolumeTargets`). Counting is `WeeklyMuscleHeatmap.frequencies`
/// rolled up per `SessionBuilderEngine.Target`, so warm-ups never count,
/// supporting work counts half, and the numbers match the builder's.
enum WeeklySetTargetEngine {

    /// `held` is under the band in a steep calorie deficit, where today's
    /// plan stops chasing sets: the deficit, not the volume, limits growth,
    /// so the shortfall isn't one.
    enum Status: Sendable {
        case under, held, inBand, over
    }

    struct Row: Identifiable, Equatable, Sendable {
        let target: SessionBuilderEngine.Target
        let sets: Int
        let band: ClosedRange<Int>
        var inCut = false
        var id: SessionBuilderEngine.Target { target }

        var status: Status {
            if sets < band.lowerBound { return inCut ? .held : .under }
            if sets > band.upperBound { return .over }
            return .inBand
        }
    }

    /// The calendar week holding `now`, always starting on Monday whatever
    /// the locale's first weekday is.
    static func week(containing now: Date, calendar: Calendar) -> DateInterval? {
        var monday = calendar
        monday.firstWeekday = 2
        return monday.dateInterval(of: .weekOfYear, for: now)
    }

    /// Rounded working sets per trained muscle since Monday. Muscles that
    /// round to zero are left out, so an empty week is an empty map.
    @MainActor
    static func weeklySets(
        from sessions: [WorkoutSession],
        library: ExerciseLibrary,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [SessionBuilderEngine.Target: Int] {
        guard let interval = Self.week(containing: now, calendar: calendar) else { return [:] }
        let inWeek = sessions.filter { $0.startedAt >= interval.start }
        // Seven days back always reaches Monday; the filter above trims it.
        let heads = WeeklyMuscleHeatmap.frequencies(
            from: inWeek, library: library, days: 7, now: now, calendar: calendar
        )
        guard !heads.isEmpty else { return [:] }
        return SessionBuilderEngine.states(recovery: [:], weekly: heads)
            .mapValues { Int($0.weeklySets.rounded()) }
            .filter { $0.value > 0 }
    }

    /// One row per trained muscle, in the builder's anatomical order.
    /// `inCut` is the steep deficit today's plan reads.
    static func rows(
        sets: [SessionBuilderEngine.Target: Int],
        experience: Exercise.Level,
        inCut: Bool = false
    ) -> [Row] {
        let target = MuscleVolumeTargets.weeklySets(for: experience)
        let band = Int(target.lowerBound)...Int(target.upperBound)
        return SessionBuilderEngine.Target.allCases.compactMap { muscle in
            sets[muscle].map { Row(target: muscle, sets: $0, band: band, inCut: inCut) }
        }
    }
}
