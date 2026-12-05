import Foundation

/// Biological Age for the Watch app and its complication. Computed on the
/// phone (`BiologicalAgeEngine`): the Watch holds no HealthKit entitlement.
///
/// Sent only once the phone has an estimate to show. Its locked, needs-age
/// and building states send nothing, so the payload carries no state of its
/// own: a nil snapshot is "not ready" and the Watch hides the row.
struct WatchBiologicalAgeSnapshot: Codable, Hashable, Sendable {
    /// Years, to one decimal, as the Biology tab shows it.
    let value: Double
    let chronologicalAge: Int

    init(value: Double, chronologicalAge: Int) {
        self.value = (value * 10).rounded() / 10
        self.chronologicalAge = chronologicalAge
    }

    /// Biological minus chronological age, to one decimal. Negative is younger.
    var delta: Double {
        ((value - Double(chronologicalAge)) * 10).rounded() / 10
    }

    var comparison: BiologicalAgeComparison { BiologicalAgeComparison(delta: delta) }

    /// "31.4", with the locale's decimal separator.
    var formattedValue: String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}

/// How Biological Age reads against the calendar. A delta under
/// `sameAgeThreshold` either way is the user's own age: a tenth of a year
/// is the precision the number is shown at.
enum BiologicalAgeComparison: Equatable, Sendable {
    case younger(years: Double)
    case same
    case older(years: Double)

    static let sameAgeThreshold = 0.1

    init(delta: Double) {
        let rounded = (delta * 10).rounded() / 10
        if abs(rounded) < Self.sameAgeThreshold {
            self = .same
        } else if rounded < 0 {
            self = .younger(years: -rounded)
        } else {
            self = .older(years: rounded)
        }
    }

    var isOlder: Bool {
        if case .older = self { return true }
        return false
    }

    /// "1.6 years younger", "Matching your age", "0.4 years older".
    var label: String {
        switch self {
        case .younger(let years):
            return String(localized: "\(Self.format(years)) years younger")
        case .same:
            return String(localized: "Matching your age")
        case .older(let years):
            return String(localized: "\(Self.format(years)) years older")
        }
    }

    private static func format(_ years: Double) -> String {
        years.formatted(.number.precision(.fractionLength(1)))
    }
}
