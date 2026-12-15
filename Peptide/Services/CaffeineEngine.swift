import Foundation

/// Caffeine in the body over the day: absorbed within the first hour,
/// then halved roughly every five hours. Pure, so the energy model, the
/// bedtime warning and the tests share one curve.
///
/// - Absorption peaks 30–60 minutes after intake; the mean half-life in
///   healthy adults is about 5 hours, ranging 2–10 (Nehlig 2018,
///   Pharmacol Rev 70:384; EFSA 2015).
/// - 75–200 mg lifts alertness and reaction time for a few hours; more
///   adds little and adds jitter (EFSA 2011 claim on 75 mg; McLellan et
///   al. 2016, Neurosci Biobehav Rev 71:294).
/// - 400 mg as late as 6 hours before bed cut sleep by about an hour
///   (Drake et al. 2013, J Clin Sleep Med 9:1195).
enum CaffeineEngine {

    struct Dose: Hashable, Sendable {
        let date: Date
        let milligrams: Double
    }

    // MARK: - Tuning

    /// Time constant of uptake: with the 5-hour half-life, blood levels
    /// peak about 50 minutes after a cup, within the 30-60 minutes
    /// reported (Nehlig 2018, Pharmacol Rev 70:384).
    static let absorptionMinutes = 15.0
    static let halfLifeHours = 5.0
    /// Points of alertness per 100 mg in the body, with diminishing
    /// returns past `fullEffectMilligrams`.
    static let pointsPer100Milligrams = 4.0
    static let fullEffectMilligrams = 200.0
    static let maxLift = 8.0
    /// The most one more usual cup may leave at bedtime: that puts the
    /// last cup about 8.5 hours before bed, in line with a meta-analysis
    /// advising coffee stop 8.8 hours before bedtime (Gardiner et al.
    /// 2023, Sleep Med Rev 69:101764).
    static let lastCupMilligrams = 25.0
    /// Caffeine still in the body at bedtime, all cups together, worth a
    /// warning: what a 200 mg energy drink 10 hours before bed leaves.
    /// Above a single cup's share, since a few morning coffees add up
    /// without one of them being late.
    static let bedtimeWarningMilligrams = 50.0
    /// Two logs of the same cup (Health and a meal entry) this close
    /// count once.
    static let duplicateWindow: TimeInterval = 20 * 60
    /// Tolerance: daily users get less lift from a cup, since much of
    /// their morning "boost" is withdrawal being reversed (James & Rogers
    /// 2005, Psychopharmacology 182:1; Rogers et al. 2010,
    /// Neuropsychopharmacology 35:1973). The lift shrinks linearly to
    /// `minimumResponse` at `toleranceMilligrams` a day.
    static let toleranceMilligrams = 400.0
    static let minimumResponse = 0.5
    /// Withdrawal: a habit of this much a day, with nothing logged for
    /// 16 hours, weighs on alertness once the morning is under way; it
    /// sets in 12–24 hours after the last dose and is mostly felt the next
    /// morning (Juliano & Griffiths 2004, Psychopharmacology 176:1), so an
    /// early last cup doesn't cost every evening.
    static let withdrawalHabitMilligrams = 150.0
    static let withdrawalPerHundredMilligrams = 1.0
    static let maxWithdrawal = 2.0
    static let withdrawalAfterDose: TimeInterval = 16 * 3600
    static let withdrawalAfterWaking: TimeInterval = 2 * 3600
    static let withdrawalRamp: TimeInterval = 2 * 3600
    /// A habit needs caffeine on this many of the week's days.
    static let habitMinimumDays = 5
    /// The cup the last-coffee time is planned for: a coffee or a shot.
    static let usualCupMilligrams = 80.0
    /// Days the habit is averaged over, before today.
    static let habitDays = 7

    // MARK: - Amounts

    /// Milligrams in the body at `date` from every dose before it.
    static func milligrams(_ doses: [Dose], at date: Date) -> Double {
        doses.reduce(0) { total, dose in
            let minutes = date.timeIntervalSince(dose.date) / 60
            guard minutes > 0 else { return total }
            let absorbed = 1 - exp(-minutes / absorptionMinutes)
            let left = pow(0.5, minutes / 60 / halfLifeHours)
            return total + dose.milligrams * absorbed * left
        }
    }

    /// Points of alertness caffeine adds at `date`: linear up to the full
    /// effect, half as steep past it, capped, and smaller for a daily
    /// user (`habit`, milligrams a day over the past week).
    static func lift(_ doses: [Dose], at date: Date, habit: Double = 0) -> Double {
        let level = milligrams(doses, at: date)
        let effective = min(level, fullEffectMilligrams) + max(0, level - fullEffectMilligrams) / 2
        return min(maxLift, effective / 100 * pointsPer100Milligrams) * response(habit: habit)
    }

    /// The share of a cup's lift a user with this daily habit still feels.
    static func response(habit: Double) -> Double {
        1 - (1 - minimumResponse) * min(1, max(0, habit) / toleranceMilligrams)
    }

    /// Points a daily habit costs with no caffeine logged in the last 16
    /// hours, rising over a couple of hours from the later of `wake + 2 h`
    /// and 16 hours after the last dose; 0 for light users or once a cup
    /// is in.
    static func withdrawal(_ doses: [Dose], at date: Date, wake: Date, habit: Double) -> Double {
        guard habit >= withdrawalHabitMilligrams else { return 0 }
        var onset = wake.addingTimeInterval(withdrawalAfterWaking)
        if let last = doses.filter({ $0.date <= date }).map(\.date).max() {
            onset = max(onset, last.addingTimeInterval(withdrawalAfterDose))
        }
        let ramp = min(1, max(0, date.timeIntervalSince(onset) / withdrawalRamp))
        return -min(maxWithdrawal, habit / 100 * withdrawalPerHundredMilligrams) * ramp
    }

    /// Average milligrams a day over the `days` before today, counting
    /// days with none; 0 unless caffeine came on `habitMinimumDays` of
    /// them, since a few cups aren't a habit to withdraw from.
    static func habit(_ doses: [Dose], days: Int, calendar: Calendar) -> Double {
        guard days > 0, Set(doses.map { calendar.startOfDay(for: $0.date) }).count >= habitMinimumDays else { return 0 }
        return doses.reduce(0) { $0 + $1.milligrams } / Double(days)
    }

    /// The latest a usual cup can be had so that it leaves less than
    /// `lastCupMilligrams` at bedtime and the day's total stays under the
    /// warning, in quarter hours; nil without a bedtime, or when even a
    /// cup now would be too late.
    static func lastCup(_ doses: [Dose], now: Date, bedtime: Date?) -> Date? {
        guard let bedtime, bedtime > now else { return nil }
        let quarter: TimeInterval = 15 * 60
        var time = Date(timeIntervalSinceReferenceDate: (bedtime.timeIntervalSinceReferenceDate / quarter).rounded(.down) * quarter)
        while time >= now {
            // The cup judged as fully taken up, so one just before bed
            // doesn't pass for having been absorbed too little to count.
            let cup = usualCupMilligrams * pow(0.5, bedtime.timeIntervalSince(time) / 3600 / halfLifeHours)
            if cup < lastCupMilligrams, milligrams(doses, at: bedtime) + cup < bedtimeWarningMilligrams {
                return time
            }
            time.addTimeInterval(-quarter)
        }
        return nil
    }

    /// Caffeine left at bedtime when it's enough to matter, else nil.
    static func leftAtBedtime(_ doses: [Dose], bedtime: Date?) -> Int? {
        guard let bedtime else { return nil }
        let left = milligrams(doses, at: bedtime)
        return left >= bedtimeWarningMilligrams ? Int(left.rounded()) : nil
    }

    /// Doses from several sources with a cup that two of them logged
    /// counted once: close in time and in amount, earlier sources win. Two
    /// cups in one source, or a pre-workout next to a coffee, both stay.
    static func merged(_ sources: [[Dose]]) -> [Dose] {
        var kept: [Dose] = []
        for source in sources {
            let earlier = kept
            kept += source.filter { dose in !earlier.contains { isSameCup($0, dose) } }
        }
        return kept.sorted { $0.date < $1.date }
    }

    private static func isSameCup(_ a: Dose, _ b: Dose) -> Bool {
        abs(a.date.timeIntervalSince(b.date)) < duplicateWindow
            && abs(a.milligrams - b.milligrams) <= max(40, 0.5 * max(a.milligrams, b.milligrams))
    }

    // MARK: - Recognising drinks

    enum Drink: CaseIterable {
        case espresso, milkCoffee, coffee, tea, energyDrink, strongEnergyDrink, preWorkout, cola

        enum Amount {
            /// Milligrams per 100 ml, and the volume of a usual serving.
            case byVolume(perHundredMillilitres: Double, usualMillilitres: Double)
            /// A fixed amount whatever volume is logged.
            case perServing(Double)
        }

        /// Nocco and Celsius carry about 180–200 mg a can, most energy
        /// drinks about 105, filter coffee about 90 a cup; a shot of
        /// espresso, alone or in a milk coffee, about 80; a pre-workout
        /// scoop about 200 (EFSA 2015; brand labels).
        var amount: Amount {
            switch self {
            case .espresso, .milkCoffee: .perServing(80)
            case .preWorkout: .perServing(200)
            case .coffee: .byVolume(perHundredMillilitres: 45, usualMillilitres: 200)
            case .tea: .byVolume(perHundredMillilitres: 20, usualMillilitres: 250)
            case .energyDrink: .byVolume(perHundredMillilitres: 32, usualMillilitres: 330)
            case .strongEnergyDrink: .byVolume(perHundredMillilitres: 55, usualMillilitres: 330)
            case .cola: .byVolume(perHundredMillilitres: 10, usualMillilitres: 330)
            }
        }

        /// Lowercased whole words or phrases, in Swedish and English.
        var keywords: [String] {
            switch self {
            case .espresso: ["espresso", "ristretto", "lungo"]
            case .milkCoffee: ["latte", "caffè latte", "cappuccino", "flat white", "cortado", "macchiato", "café au lait"]
            case .coffee: ["kaffe", "coffee", "americano", "bryggkaffe", "snabbkaffe", "iskaffe", "kokkaffe"]
            case .tea: ["matcha", "chai", "chai latte", "matcha latte", "te", "tea", "teh", "mate", "yerba mate"]
            case .energyDrink: ["red bull", "redbull", "monster", "monster energy", "energidryck", "energy drink", "powerking", "battery"]
            case .strongEnergyDrink: ["nocco", "celsius"]
            case .preWorkout: ["pre workout", "preworkout", "pwo"]
            case .cola: ["cola", "pepsi", "coca", "guarana"]
            }
        }
    }

    /// Words that mean the drink has no caffeine, or that the name is a
    /// food flavoured with it or something taken with it.
    static let decafKeywords = [
        "koffeinfri", "koffeinfritt", "decaf", "rooibos", "örtte", "herbal", "caffeine free", "zero caffeine", "kamomill", "chamomile",
        "kaka", "kakor", "cake", "tårta", "bulle", "kaffeglass", "ice cream", "till kaffe", "for coffee", "creamer",
    ]

    /// The caffeinated drink a logged name describes, matched on whole
    /// words so "steak" is not tea. The longest match wins, so a chai
    /// latte is tea; on a tie a pre-workout or energy drink beats coffee.
    static func drink(named name: String) -> Drink? {
        let words = " " + String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }) + " "
        func mentions(_ keyword: String) -> Bool { words.contains(" \(keyword) ") }
        guard !decafKeywords.contains(where: mentions) else { return nil }
        let order: [Drink] = [.preWorkout, .strongEnergyDrink, .energyDrink, .espresso, .milkCoffee, .coffee, .tea, .cola]
        let matches = order.enumerated().compactMap { rank, drink in
            drink.keywords.filter(mentions).map(\.count).max().map { (drink: drink, length: $0, rank: rank) }
        }
        return matches.min { $0.length == $1.length ? $0.rank < $1.rank : $0.length > $1.length }?.drink
    }

    /// Cans whose usual size differs from the drink's: Red Bull comes in
    /// 250 ml, Monster in 500, Celsius in 355.
    static let canMillilitres: [(keyword: String, millilitres: Double)] = [
        ("red bull", 250), ("redbull", 250), ("monster", 500), ("celsius", 355),
    ]

    /// Caffeine in a logged drink of `millilitres`, or a usual serving:
    /// the brand's own can when `name` names one.
    static func milligrams(in drink: Drink, millilitres: Double?, name: String = "") -> Double {
        switch drink.amount {
        case .perServing(let milligrams):
            return milligrams
        case .byVolume(let perHundred, let usual):
            let volume = millilitres.flatMap { $0 > 0 ? $0 : nil } ?? brandMillilitres(name) ?? usual
            return perHundred * volume / 100
        }
    }

    private static func brandMillilitres(_ name: String) -> Double? {
        let words = " " + String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }) + " "
        return canMillilitres.first { words.contains(" \($0.keyword) ") }?.millilitres
    }
}
