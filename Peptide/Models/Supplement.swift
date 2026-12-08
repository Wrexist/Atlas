import Foundation

/// A daily supplement — creatine, vitamin D, omega-3 — checked off once a
/// day. Deliberately not a protocol: no cycle, no dose schedule, no
/// inventory, just "did I take it today".
///
/// Travels on `UserProfile` (the residual sync blob) so the list and its
/// history follow the user to every device. The taken days live on the
/// supplement itself as compact day keys rather than one record per tap,
/// so a year of five supplements stays a few kilobytes.
struct Supplement: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    /// Free text in the user's own words ("5 g", "2 000 IE"). Empty is
    /// fine — plenty of people just take "one".
    var dose: String
    /// SF Symbol shown on the Today row.
    var symbol: String
    /// When in the day it's taken, as minutes after local midnight. Nil
    /// means any time; it also orders the Today rows.
    var minuteOfDay: Int?
    /// Fires a nudge at `minuteOfDay` on days it isn't checked off yet.
    /// Ignored while `minuteOfDay` is nil.
    var reminderEnabled: Bool
    /// Local days it was taken, as `SupplementEngine.dayKey` values in
    /// ascending order. Sorted so the encoded blob is stable byte for byte.
    var takenDays: [String]
    let createdAt: Date
    /// The `SupplementCatalog` entry it was added from. Nil for one typed
    /// by hand or added before the catalog; those match by name instead.
    var catalogID: String?
    /// The meal or moment it's taken with. While set, `minuteOfDay`
    /// follows that moment's time (see `SupplementPlanEngine`).
    var moment: SupplementMoment?
    /// What one serving holds, read from the label by a scan. Lets the
    /// day plan add up what several products give of the same thing.
    var ingredients: [SupplementIngredient]?
    /// Servings a day from the label's directions.
    var servingsPerDay: Double?
    /// The package barcode it was scanned from, so scanning it again
    /// finds it.
    var barcode: String?
    /// Minutes after midnight of the latest same-day check-offs, oldest
    /// first, capped at `SupplementRhythmEngine.sampleLimit`. Lets the
    /// reminder learn when it actually gets taken.
    var takenMinutes: [Int]?
    /// Day key of the newest `takenMinutes` sample, so undoing today's
    /// check-off never removes an earlier day's sample.
    var latestTakenDay: String?

    init(
        id: UUID = UUID(),
        name: String,
        dose: String = "",
        symbol: String = Supplement.defaultSymbol,
        minuteOfDay: Int? = nil,
        reminderEnabled: Bool = false,
        takenDays: [String] = [],
        createdAt: Date = Date(),
        catalogID: String? = nil,
        moment: SupplementMoment? = nil,
        ingredients: [SupplementIngredient]? = nil,
        servingsPerDay: Double? = nil,
        barcode: String? = nil,
        takenMinutes: [Int]? = nil
    ) {
        self.id = id
        self.name = name
        self.dose = dose
        self.symbol = symbol
        self.minuteOfDay = minuteOfDay
        self.reminderEnabled = reminderEnabled
        self.takenDays = takenDays
        self.createdAt = createdAt
        self.catalogID = catalogID
        self.moment = moment
        self.ingredients = ingredients
        self.servingsPerDay = servingsPerDay
        self.barcode = barcode
        self.takenMinutes = takenMinutes
    }

    static let defaultSymbol = "pills.fill"

    /// "08:00" in the user's clock style, or nil for any time of day.
    func timeText(calendar: Calendar = .current) -> String? {
        guard let minuteOfDay,
              let date = calendar.date(
                  bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0,
                  of: calendar.startOfDay(for: Date())
              )
        else { return nil }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// "5 g · 12:30 with lunch", whichever parts are set.
    var detailText: String {
        let when = [timeText(), moment?.phrase].compactMap { $0 }.joined(separator: " ")
        return [dose.isEmpty ? nil : dose, when.isEmpty ? nil : when].compactMap { $0 }.joined(separator: " · ")
    }
}

/// One active ingredient of a scanned product, per serving.
struct SupplementIngredient: Codable, Hashable, Sendable {
    /// As printed: "Magnesium (as bisglycinate)".
    let name: String
    /// The catalog entry it is, when one fits.
    let catalogID: String?
    let amount: Double?
    /// g, mg, µg, IU, ml or CFU.
    let unit: String?
}
