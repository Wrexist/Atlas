import Foundation

/// Learns when each supplement actually gets checked off and offers to
/// move its reminder there. A reminder tied to a meal moves to the meal
/// the user really takes it with; one at a fixed time moves to the usual
/// time. It only asks once there are enough check-offs and the gap is
/// big enough to matter, and the user decides.
enum SupplementRhythmEngine {
    /// Check-off times kept per supplement.
    static let sampleLimit = 14
    /// Check-offs needed before the usual time means anything.
    static let minimumSamples = 5
    /// A gap smaller than this isn't worth a question.
    static let moveMinutes = 30
    /// How long "Keep my time" holds for one supplement.
    static let keepDays = 60

    struct Suggestion: Identifiable, Equatable, Sendable {
        let supplement: Supplement
        /// The usual check-off time, minutes after midnight.
        let usualMinute: Int
        /// Set when the reminder follows a meal: the one closer to the usual time.
        let moment: SupplementMoment?
        /// Set when the reminder is at a fixed time: the usual time, to five minutes.
        let minute: Int?
        var id: UUID { supplement.id }
    }

    /// The supplement with `now`'s clock time added to its check-offs.
    static func recording(_ supplement: Supplement, at now: Date, calendar: Calendar) -> Supplement {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        var copy = supplement
        copy.takenMinutes = Array(((supplement.takenMinutes ?? []) + [minute]).suffix(sampleLimit))
        copy.latestTakenDay = SupplementEngine.dayKey(for: now, calendar: calendar)
        return copy
    }

    /// The supplement without today's sample: an undone check-off
    /// shouldn't teach the reminder anything. A check-off recorded on
    /// another day (or before samples existed) stays.
    static func droppingToday(_ supplement: Supplement, on now: Date, calendar: Calendar) -> Supplement {
        guard supplement.latestTakenDay == SupplementEngine.dayKey(for: now, calendar: calendar) else { return supplement }
        var copy = supplement
        copy.takenMinutes = supplement.takenMinutes.map { Array($0.dropLast()) }
        copy.latestTakenDay = nil
        return copy
    }

    /// The median check-off time, once there are `minimumSamples`.
    static func usualMinute(_ supplement: Supplement) -> Int? {
        guard let minutes = supplement.takenMinutes, minutes.count >= minimumSamples else { return nil }
        // Measured as offsets from one sample so times either side of
        // midnight (23:50, 00:10) stay together instead of averaging to noon.
        let day = 24 * 60
        let reference = minutes[0]
        let offsets = minutes.map { (($0 - reference + day / 2) % day + day) % day - day / 2 }.sorted()
        let middle = offsets.count / 2
        let median = offsets.count.isMultiple(of: 2) ? (offsets[middle - 1] + offsets[middle]) / 2 : offsets[middle]
        return ((reference + median) % day + day) % day
    }

    /// Moments the catalog allows for the supplement; every moment for
    /// one the catalog doesn't know. Check-off habits never override
    /// timing guidance such as "before training".
    static func allowedMoments(_ supplement: Supplement) -> [SupplementMoment] {
        SupplementCatalog.entry(for: supplement).map { SupplementPlanEngine.moments(for: $0.timing) } ?? SupplementMoment.allCases
    }

    /// What to move the reminder to, or nil when it already fits.
    static func suggestion(for supplement: Supplement, times: SupplementPlanEngine.Times) -> Suggestion? {
        guard supplement.reminderEnabled, let usual = usualMinute(supplement) else { return nil }
        if let current = supplement.moment {
            let currentGap = LearnedTimeEngine.distance(usual, times.minute(of: current))
            guard currentGap >= moveMinutes,
                  let best = allowedMoments(supplement).min(by: {
                      LearnedTimeEngine.distance(usual, times.minute(of: $0)) < LearnedTimeEngine.distance(usual, times.minute(of: $1))
                  }),
                  best != current,
                  LearnedTimeEngine.distance(usual, times.minute(of: best)) + moveMinutes <= currentGap
            else { return nil }
            return Suggestion(supplement: supplement, usualMinute: usual, moment: best, minute: nil)
        }
        guard let planned = supplement.minuteOfDay, LearnedTimeEngine.distance(usual, planned) >= moveMinutes
        else { return nil }
        let rounded = (usual + 2) / 5 * 5 % (24 * 60)
        return Suggestion(supplement: supplement, usualMinute: usual, moment: nil, minute: rounded)
    }

    /// Suggestions for the list, leaving out supplements kept within `keepDays`.
    /// Checked off at least once in the last `sampleLimit` days: old
    /// samples from a supplement the user stopped taking teach nothing.
    static func isTakenLately(_ supplement: Supplement, now: Date, calendar: Calendar) -> Bool {
        let today = calendar.startOfDay(for: now)
        return (0..<sampleLimit).contains { offset in
            calendar.date(byAdding: .day, value: -offset, to: today)
                .map { supplement.takenDays.contains(SupplementEngine.dayKey(for: $0, calendar: calendar)) } ?? false
        }
    }

    static func suggestions(
        _ supplements: [Supplement],
        times: SupplementPlanEngine.Times,
        kept: [String: Date],
        now: Date,
        calendar: Calendar
    ) -> [Suggestion] {
        supplements.compactMap { supplement in
            if let date = kept[supplement.id.uuidString],
               (calendar.dateComponents([.day], from: date, to: now).day ?? 0) < keepDays {
                return nil
            }
            guard isTakenLately(supplement, now: now, calendar: calendar) else { return nil }
            return suggestion(for: supplement, times: times)
        }
    }

    /// The supplement with its reminder moved, its check-off history
    /// cleared so the next suggestion learns from the new time.
    static func applying(_ suggestion: Suggestion, times: SupplementPlanEngine.Times) -> Supplement {
        var copy = suggestion.supplement
        if let moment = suggestion.moment {
            copy.moment = moment
            copy.minuteOfDay = times.minute(of: moment)
        } else if let minute = suggestion.minute {
            copy.minuteOfDay = minute
        }
        copy.takenMinutes = []
        return copy
    }
}
