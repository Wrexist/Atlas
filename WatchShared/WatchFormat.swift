import Foundation

enum WatchFormat {
    /// "7h 12m", "45m": the compact form both the Sleep page and the
    /// Sleep complication use.
    static func duration(minutes: Int) -> String {
        Duration.seconds(minutes * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    /// "82%": Recovery as the phone shows it, a percent of full recovery.
    static func recovery(_ score: Int) -> String {
        (Double(score) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    /// Mirrors `MomentumEngine.Tier.name` for the raw tier the phone
    /// sends; anything unknown reads as the entry tier, like its colour.
    static func tierName(_ raw: String?) -> String {
        switch raw {
        case "silver": return String(localized: "Silver")
        case "gold": return String(localized: "Gold")
        case "platinum": return String(localized: "Platinum")
        case "diamond": return String(localized: "Diamond")
        default: return String(localized: "Bronze")
        }
    }

    /// "5 minutes ago", counted from `reference`. A complication draws a
    /// timeline built ahead of time, so counting from the clock at render
    /// would give every future entry the same age.
    static func relative(_ date: Date, to reference: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: reference)
    }

    /// Clock pattern for an elapsed workout: hours appear once there are any.
    static func elapsedPattern(seconds: Int) -> Duration.TimeFormatStyle.Pattern {
        seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
    }
}

/// Weight on the wrist: canonical kilograms in, the phone's unit out.
/// Built from `WatchData.measurementUnit`; an older phone that doesn't
/// send it gets metric, the unit the weights are stored in. The one
/// place the Watch reads that unit, so every page agrees on the default.
struct WatchWeightUnit {
    let isImperial: Bool

    init(_ measurementUnit: String?) {
        isImperial = measurementUnit == "imperial"
    }

    /// Mirrors `MeasurementUnit.weightSuffix`: the symbol is the same in
    /// every locale Atlas ships.
    var symbol: String { isImperial ? "lb" : "kg" }

    /// One Crown detent: the smallest plate pair in each system.
    var step: Double { isImperial ? 5 : 2.5 }

    func display(_ kilograms: Double) -> Double {
        isImperial ? kilograms * Self.poundsPerKilogram : kilograms
    }

    func kilograms(_ display: Double) -> Double {
        isImperial ? display / Self.poundsPerKilogram : display
    }

    /// "62.5", "135": to the half unit, which is as fine as plates go.
    func format(_ kilograms: Double) -> String {
        ((display(kilograms) * 2).rounded() / 2)
            .formatted(.number.precision(.fractionLength(0...1)))
    }

    private static let poundsPerKilogram = 2.20462

    /// The unit with what the number means: "kg", or "kg added" for a
    /// bodyweight set, "kg assist", "kg per side", "kg per hand", so a
    /// pull-up never reads as a plain 0 kg load.
    func caption(for measurement: WatchSetMeasurement?) -> String {
        switch measurement?.meaning ?? .load {
        case .load: symbol
        case .added: String(localized: "\(symbol) added")
        case .assistance: String(localized: "\(symbol) assist")
        case .perSide: String(localized: "\(symbol) per side")
        case .perHand: String(localized: "\(symbol) per hand")
        }
    }
}
