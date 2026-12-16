import Foundation

/// A pause the user turns on himself when sick, injured, travelling or off: the
/// routine reminders hold until `resumeAt`, and paused days count neither
/// for nor against the minimum day or a streak. Never guessed: a wrong
/// automatic pause would mute reminders without anyone noticing. Dose
/// reminders are never part of it.
struct RoutinePause: Codable, Equatable, Sendable {
    enum Reason: String, Codable, CaseIterable, Sendable {
        case sick, travel, timeOff, injured
    }

    /// The part of the body an injury keeps out of training. Training
    /// goes on around it: only the muscles it moves rest.
    enum InjuryArea: String, Codable, CaseIterable, Sendable {
        case shoulder, armWrist, back, hipKnee, ankle
    }

    var reason: Reason
    /// When the pause was turned on.
    var start: Date
    /// When the reminders come back: local midnight starting the first
    /// day back, or the moment the pause was ended early.
    var resumeAt: Date
    /// Every day a pause has covered (`DayKey.compact`), this one and
    /// earlier ones. Kept after a pause ends, so a past week or streak
    /// reads the same later as it did during the pause.
    var dayKeys: Set<String>
    /// The newer pause wins a sync, like the work hours.
    var updatedAt: Date
    /// Set only for an injury the user placed; nil rests the whole routine.
    var area: InjuryArea? = nil

    private enum CodingKeys: String, CodingKey {
        case reason, start, resumeAt, dayKeys, updatedAt, area
    }

    /// Sorted, so equal values encode to equal bytes and the profile blob
    /// isn't rewritten for a reordered set.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(reason, forKey: .reason)
        try container.encode(start, forKey: .start)
        try container.encode(resumeAt, forKey: .resumeAt)
        try container.encode(dayKeys.sorted(), forKey: .dayKeys)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(area, forKey: .area)
    }
}
