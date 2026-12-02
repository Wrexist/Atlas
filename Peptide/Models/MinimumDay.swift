import Foundation

/// The floor that keeps a day: a few small things that still count on a
/// bad day. A day that meets them is a whole day, and five a week keeps
/// the week, so one missed day never undoes anything.
struct MinimumDay: Codable, Equatable, Sendable {
    enum Part: String, Codable, CaseIterable, Sendable {
        case logFood, protein, walk, checkIn
    }

    var parts: Set<Part>
    /// Days the minimum was met (`DayKey.compact`). Only ever added to,
    /// so the running total can't drop when a part is changed later.
    var metDayKeys: Set<String>

    /// Food logged and a check-in: both doable on a bad day. The full
    /// protein target rarely is, so it's offered but not preset. Only
    /// read while `UserProfile.minimumDay` is nil; a stored minimum keeps
    /// its own parts.
    static let `default` = MinimumDay(parts: [.logFood, .checkIn], metDayKeys: [])
    /// About ten minutes of walking.
    static let walkSteps = 1_000
    static let weeklyGoal = 5

    private enum CodingKeys: String, CodingKey {
        case parts, metDayKeys
    }

    /// Sorted arrays, so equal values encode to equal bytes and the
    /// profile blob isn't rewritten for a reordered set.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(parts.map(\.rawValue).sorted(), forKey: .parts)
        try container.encode(metDayKeys.sorted(), forKey: .metDayKeys)
    }
}

extension MinimumDay {
    /// A part this build doesn't know (added by a newer one) is dropped
    /// rather than failing the whole minimum.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawParts = try container.decode([String].self, forKey: .parts)
        self.init(
            parts: Set(rawParts.compactMap(Part.init(rawValue:))),
            metDayKeys: try container.decode(Set<String>.self, forKey: .metDayKeys)
        )
    }
}
