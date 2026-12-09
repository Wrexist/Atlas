import Foundation

/// Suggests supplements the user's own data points to, and only from the
/// catalog's well-supported, low-risk end: creatine for regular strength
/// training, vitamin D in the dark months, omega-3 when the log has little
/// fish, protein powder when protein keeps falling short, fibre when the
/// log is low in it, magnesium when sleep runs short, B12 for a plant-based
/// diet or medicines that lower it, folic acid around pregnancy, vitamin
/// D and iron from the user's own blood results, and
/// nothing the user's health facts advise against. Every suggestion
/// says which numbers it came from. It re-reads the last weeks each time,
/// so it follows the user as they change, and a "Not for me" stays
/// answered for months. Adaptogens and anything with real interactions
/// are never pushed; the user can still find them in the catalog.
enum SupplementAdviceEngine {

    /// What the last weeks look like.
    struct Signals: Equatable, Sendable {
        /// Days in the last two weeks with at least one meal logged.
        var loggedDays: Int = 0
        var averageProteinG: Double?
        var proteinTargetG: Double?
        /// Fish meals a week in the log, once there's a week of it.
        var fishMealsPerWeek: Double?
        /// Average on days whose every food states its fibre.
        var averageFiberG: Double?
        var strengthSessionsLast28Days: Int = 0
        var averageSleepHours: Double?
        var averageDaylightMinutes: Double?
        /// 1...12, for the Nordic dark season.
        var month: Int
        /// The newest blood results from the last year, in the lab
        /// panel's canonical ng/mL.
        var latestVitaminD: LabReading?
        var latestFerritin: LabReading?
    }

    struct LabReading: Equatable, Sendable {
        let value: Double
        let date: Date
    }

    /// Lab results older than this no longer steer the advice.
    static let labMaxAgeDays = 365

    /// The newest `panel` result taken within `labMaxAgeDays` of `now`.
    static func latest(_ panel: LabPanel, in labs: [LabValue], now: Date, calendar: Calendar) -> LabReading? {
        guard let cutoff = calendar.date(byAdding: .day, value: -labMaxAgeDays, to: now) else { return nil }
        return labs
            .filter { $0.panel == panel && $0.date >= cutoff && $0.date <= now }
            .max { $0.date < $1.date }
            .map { LabReading(value: $0.value, date: $0.date) }
    }

    struct Advice: Identifiable, Equatable, Sendable {
        let catalogID: String
        /// Why, in the user's numbers.
        let reason: String
        /// Higher first.
        let score: Int
        var id: String { catalogID }
    }

    /// A supplement on the list that's mostly not getting taken.
    struct Slipping: Identifiable, Equatable, Sendable {
        let supplement: Supplement
        let takenDays: Int
        let window: Int
        var id: UUID { supplement.id }
    }

    static let maxShown = 3
    /// How long a "Not for me" holds before the same advice may return.
    static let dismissalDays = 120

    // MARK: - Advice

    /// The strongest suggestions not already on the list and not turned
    /// down within `dismissalDays`.
    static func advice(
        _ signals: Signals,
        facts: HealthFacts? = nil,
        supplements: [Supplement],
        dismissed: [String: Date],
        now: Date,
        calendar: Calendar
    ) -> [Advice] {
        let onList = Set(supplements.compactMap { SupplementCatalog.entry(for: $0)?.id })
        let stillDismissed = Set(dismissed.compactMap { id, date -> String? in
            let days = calendar.dateComponents([.day], from: date, to: now).day ?? 0
            return days < dismissalDays ? id : nil
        })
        return candidates(signals, facts: facts)
            .filter { !onList.contains($0.catalogID) && !stillDismissed.contains($0.catalogID) }
            .filter { advice in
                SupplementCatalog.entry(id: advice.catalogID).map {
                    !SupplementSafetyEngine.isAdvisedAgainst($0, facts: facts)
                } ?? true
            }
            .sorted { ($0.score, $1.catalogID) > ($1.score, $0.catalogID) }
            .prefix(maxShown)
            .map { $0 }
    }

    static func candidates(_ signals: Signals, facts: HealthFacts? = nil) -> [Advice] {
        var found = factCandidates(facts)

        if signals.strengthSessionsLast28Days >= 6 {
            found.append(Advice(
                catalogID: "creatine",
                reason: String(localized: "You've done \(signals.strengthSessionsLast28Days) strength sessions in 4 weeks. Creatine is the best-studied way to get more out of them."),
                score: 90
            ))
        }

        if let vitaminD = vitaminDAdvice(signals) {
            found.append(vitaminD)
        }

        if let ferritin = signals.latestFerritin, ferritin.value < 30 {
            found.append(Advice(
                catalogID: "iron",
                reason: String(localized: "Your ferritin was \(labText(ferritin.value)) ng/mL in \(ferritin.date.formatted(.dateTime.month(.wide).year())). Under 30 usually means low iron stores. Ask your doctor whether iron suits you."),
                score: 90
            ))
        }

        if facts?.diet != .vegan,
           let protein = signals.averageProteinG, let target = signals.proteinTargetG, target > 0,
           signals.loggedDays >= 5, protein < target * 0.85 {
            found.append(Advice(
                catalogID: "whey",
                reason: String(localized: "You've averaged \(Int(protein.rounded())) g protein a day against your goal of \(Int(target.rounded())) g. A shake adds about 25 g; food works just as well."),
                score: 75
            ))
        }

        if let fish = signals.fishMealsPerWeek, fish < 1 {
            found.append(Advice(
                catalogID: "omega3",
                reason: String(localized: "Your log has fish about \(fish.formatted(.number.precision(.fractionLength(0...1)))) times a week. Twice a week is the usual advice."),
                score: 70
            ))
        }

        if let fiber = signals.averageFiberG, fiber < 20 {
            found.append(Advice(
                catalogID: "psyllium",
                reason: String(localized: "About \(Int(fiber.rounded())) g fibre a day in your log; 25–35 g is recommended. More vegetables and whole grains come first."),
                score: 55
            ))
        }

        if let sleep = signals.averageSleepHours, sleep < 6.5 {
            found.append(Advice(
                catalogID: "magnesium",
                reason: String(localized: "You've slept \(sleep.formatted(.number.precision(.fractionLength(1)))) hours a night on average. Magnesium may help a little; regular sleep times matter more."),
                score: 40
            ))
        }

        return found
    }

    /// A blood result decides when there is one from the last year:
    /// under 20 ng/mL is low, 20–30 borderline, above 30 enough. Without
    /// one, the Nordic dark season does.
    static func vitaminDAdvice(_ signals: Signals) -> Advice? {
        if let test = signals.latestVitaminD {
            let ngPerML = labText(test.value)
            let nmolPerL = Int((test.value * 2.496).rounded())
            let month = test.date.formatted(.dateTime.month(.wide).year())
            if test.value < 20 {
                return Advice(
                    catalogID: "vitaminD",
                    reason: String(localized: "Your vitamin D was \(ngPerML) ng/mL (\(nmolPerL) nmol/L) in \(month). Under 20 ng/mL is low."),
                    score: 98
                )
            }
            // Borderline is worth acting on only while the sun can't help.
            if test.value < 30 && isDarkSeason(signals.month) {
                return Advice(
                    catalogID: "vitaminD",
                    reason: String(localized: "Your vitamin D was \(ngPerML) ng/mL (\(nmolPerL) nmol/L) in \(month), on the low side of normal."),
                    score: 88
                )
            }
            return nil
        }
        guard isDarkSeason(signals.month) else { return nil }
        let reason: String
        if let daylight = signals.averageDaylightMinutes, daylight < 30 {
            reason = String(localized: "About \(Int(daylight.rounded())) minutes of daylight a day lately, and the Nordic sun is too low for vitamin D until April.")
        } else {
            reason = String(localized: "From October to April the Nordic sun is too low for your skin to make vitamin D.")
        }
        return Advice(catalogID: "vitaminD", reason: reason, score: 85)
    }

    /// A lab value as measured: one decimal kept, so 19.6 never reads as
    /// 20 next to "under 20 is low".
    static func labText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// Suggestions that follow from the health facts alone.
    static func factCandidates(_ facts: HealthFacts?) -> [Advice] {
        guard let facts else { return [] }
        var found: [Advice] = []

        switch facts.diet {
        case .vegan:
            found.append(Advice(
                catalogID: "vitaminB12",
                reason: String(localized: "You eat vegan. B12 comes almost only from animal foods, so a supplement or fortified foods are needed."),
                score: 95
            ))
        case .vegetarian:
            found.append(Advice(
                catalogID: "vitaminB12",
                reason: String(localized: "You eat vegetarian. Dairy and eggs give some B12, but many vegetarians still run low."),
                score: 65
            ))
        case .omnivore, nil:
            if facts.flags.contains(.diabetesMedicine) || facts.flags.contains(.acidReducer) {
                found.append(Advice(
                    catalogID: "vitaminB12",
                    reason: String(localized: "Metformin and stomach acid medicine can lower B12 over time. A blood test shows whether you need it."),
                    score: 60
                ))
            }
        }

        if facts.pregnancy == .planning || facts.pregnancy == .pregnant {
            found.append(Advice(
                catalogID: "folate",
                reason: String(localized: "Folic acid is advised from a month before pregnancy until week 12. It lowers the risk of neural tube defects."),
                score: 95
            ))
        }

        return found
    }

    static func isDarkSeason(_ month: Int) -> Bool {
        month >= 10 || month <= 4
    }

    // MARK: - Adherence

    /// Supplements on the list for at least `window` days that were taken
    /// on fewer than 40 % of them, worst first. Days a routine pause
    /// covered (`pausedDayKeys`, `DayKey.compact`) and the supplement
    /// wasn't taken leave the window instead of counting as missed; a
    /// window left shorter than half is not judged.
    static func slipping(
        _ supplements: [Supplement],
        now: Date,
        calendar: Calendar,
        window: Int = 14,
        pausedDayKeys: Set<String> = []
    ) -> [Slipping] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -window, to: today) else { return [] }
        let days = (1...window).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        return supplements.compactMap { supplement -> Slipping? in
            guard calendar.startOfDay(for: supplement.createdAt) <= start else { return nil }
            let taken = days.filter { SupplementEngine.isTaken(supplement, on: $0, calendar: calendar) }.count
            let paused = days.filter {
                pausedDayKeys.contains(DayKey.compact($0, calendar: calendar))
                    && !SupplementEngine.isTaken(supplement, on: $0, calendar: calendar)
            }.count
            let judged = days.count - paused
            guard judged * 2 >= window, Double(taken) < Double(judged) * 0.4 else { return nil }
            return Slipping(supplement: supplement, takenDays: taken, window: judged)
        }
        .sorted { $0.takenDays < $1.takenDays }
    }

    // MARK: - Reading the log

    /// Words that mark a meal as fish or seafood, in English and Swedish.
    static let fishWords = [
        "fish", "fisk", "salmon", "lax", "mackerel", "makrill", "herring", "sill", "sardin", "tuna", "tonfisk",
        "cod", "torsk", "trout", "öring", "röding", "shrimp", "räk", "prawn", "seafood", "skaldjur",
        "pollock", "sej", "haddock", "kolja", "sushi",
    ]

    static func isFish(_ mealName: String) -> Bool {
        let name = mealName.lowercased()
        return fishWords.contains { name.contains($0) }
    }

    /// Diet signals from `days` of meal entries, oldest or newest first.
    static func dietSignals(_ days: [[MealEntry]], into signals: inout Signals) {
        let logged = days.filter { !$0.isEmpty }
        signals.loggedDays = logged.count
        guard !logged.isEmpty else { return }
        signals.averageProteinG = Double(logged.map { $0.reduce(0) { $0 + $1.proteinG } }.reduce(0, +)) / Double(logged.count)
        if logged.count >= 7 {
            let fishMeals = logged.flatMap { $0 }.filter { isFish($0.name) }.count
            signals.fishMealsPerWeek = Double(fishMeals) / Double(days.count) * 7
        }
        let fiberDays = logged.compactMap { meals -> Double? in
            let values = meals.map(\.fiberG)
            guard !values.contains(where: { $0 == nil }) else { return nil }
            return values.compactMap { $0 }.reduce(0, +)
        }
        if fiberDays.count >= 5 {
            signals.averageFiberG = fiberDays.reduce(0, +) / Double(fiberDays.count)
        }
    }
}
