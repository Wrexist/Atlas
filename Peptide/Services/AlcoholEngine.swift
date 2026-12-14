import Foundation

/// Alcohol in the body over the day and what it does to energy: drowsy
/// while it is being cleared, and after a heavy evening a slower next
/// morning on top of what the night's sleep and heart rate already show.
/// Pure, so the energy model and the tests share one curve.
///
/// - Taken up over the first half hour or so, then cleared at a steady
///   7 g an hour or so, whatever the amount (zero-order; Jones 2010,
///   Forensic Sci Int 200:1).
/// - Past the first rise, alcohol sedates: sleepiness grows with the
///   amount on board (Roehrs & Roth 2001, Alcohol Res Health 25:101).
/// - Heavy drinking leaves next-day fatigue and slower reactions beyond
///   what poorer sleep explains (Verster et al. 2020, J Clin Med 9:116;
///   McKinney et al. 2012, Alcohol Alcohol 47:270). Lighter evenings show
///   up mostly through sleep and heart rate, which Recovery already reads.
enum AlcoholEngine {

    struct Dose: Hashable, Sendable {
        let date: Date
        /// Grams of pure alcohol.
        let grams: Double
    }

    // MARK: - Tuning

    /// A Swedish standard drink: 12 g, a small beer, a glass of wine or
    /// 4 cl of spirits. Health logs drinks as a count of these.
    static let standardDrinkGrams = 12.0
    static let absorptionMinutes = 30.0
    static let clearedGramsPerHour = 7.0
    /// Points of drowsiness per gram still in the body, past the first
    /// small amount, up to a cap.
    static let pointsPerGram = 0.25
    static let freeGrams = 6.0
    static let maxDrowsiness = 10.0
    /// The evening before: past this many standard drinks, each more
    /// costs points the next morning, fading out over the morning.
    static let hangoverFreeDrinks = 3.0
    static let hangoverPerDrink = 2.0
    static let maxHangover = 8.0
    static let hangoverFade: TimeInterval = 8 * 3600
    /// Ethanol's density, for grams from millilitres and strength.
    static let gramsPerMillilitre = 0.789

    // MARK: - Amounts

    /// Grams still in the body at `date`: each drink taken up over its
    /// first half hour, the total cleared at a steady rate.
    static func grams(_ doses: [Dose], at date: Date) -> Double {
        var level = 0.0
        var time = doses.map(\.date).min() ?? date
        let step: TimeInterval = 5 * 60
        while time < date {
            let end = min(time.addingTimeInterval(step), date)
            let hours = end.timeIntervalSince(time) / 3600
            let taken = doses.reduce(0) { $0 + absorbed($1, by: end) - absorbed($1, by: time) }
            level = max(0, level + taken - clearedGramsPerHour * hours)
            time = end
        }
        return level
    }

    private static func absorbed(_ dose: Dose, by date: Date) -> Double {
        let minutes = date.timeIntervalSince(dose.date) / 60
        guard minutes > 0 else { return 0 }
        return dose.grams * (1 - exp(-minutes / (absorptionMinutes / 3)))
    }

    /// Points alcohol on board takes off at `date`.
    static func drowsiness(_ doses: [Dose], at date: Date) -> Double {
        let level = grams(doses.filter { $0.date < date }, at: date)
        return -min(maxDrowsiness, max(0, level - freeGrams) * pointsPerGram)
    }

    /// Points a heavy evening before `wake` takes off at `date`, fading
    /// out over the morning. Drinks in the 18 hours before waking count.
    static func hangover(_ doses: [Dose], wake: Date, at date: Date) -> Double {
        let evening = doses.filter { $0.date < wake && $0.date > wake.addingTimeInterval(-18 * 3600) }
        let drinks = evening.reduce(0) { $0 + $1.grams } / standardDrinkGrams
        let heavy = min(maxHangover, max(0, drinks - hangoverFreeDrinks) * hangoverPerDrink)
        guard heavy > 0 else { return 0 }
        let since = date.timeIntervalSince(wake)
        guard since >= 0 else { return -heavy }
        return -heavy * max(0, 1 - since / hangoverFade)
    }

    /// Drinks logged in the app plus Health's, with a Health drink
    /// within half an hour of one in the app taken as the same drink.
    static func merged(_ app: [Dose], health: [Dose]) -> [Dose] {
        let extra = health.filter { drink in !app.contains { abs($0.date.timeIntervalSince(drink.date)) < 30 * 60 } }
        return (app + extra).sorted { $0.date < $1.date }
    }

    // MARK: - Recognising drinks

    enum Drink: CaseIterable {
        case beer, strongBeer, cider, wine, fortifiedWine, spirits, cocktail

        /// Typical strength, share of volume, and the usual serving in ml.
        var strength: Double {
            switch self {
            case .beer: 0.045
            case .strongBeer: 0.06
            case .cider: 0.045
            case .wine: 0.125
            case .fortifiedWine: 0.18
            case .spirits: 0.40
            case .cocktail: 0.12
            }
        }

        var usualMillilitres: Double {
            switch self {
            case .beer, .strongBeer, .cider: 330
            case .wine: 150
            case .fortifiedWine: 75
            case .spirits: 40
            case .cocktail: 150
            }
        }

        /// Lowercased whole words or phrases, in Swedish and English.
        var keywords: [String] {
            switch self {
            case .beer: ["öl", "beer", "lager", "pilsner", "pils", "folköl", "mellanöl", "ale", "stout", "porter", "veteöl"]
            case .strongBeer: ["starköl", "ipa", "double ipa"]
            case .cider: ["cider"]
            case .wine: ["vin", "wine", "rödvin", "vitt vin", "vitvin", "rosé", "rosévin", "bubbel", "prosecco", "cava", "champagne", "mousserande"]
            case .fortifiedWine: ["portvin", "sherry", "glögg", "vermouth"]
            case .spirits: ["sprit", "vodka", "whisky", "whiskey", "gin", "rum", "tequila", "snaps", "cognac", "konjak", "brännvin", "jäger", "jägermeister", "likör", "liqueur"]
            case .cocktail: ["cocktail", "gin och tonic", "gin tonic", "g&t", "mojito", "margarita", "spritz", "aperol spritz", "negroni"]
            }
        }
    }

    /// Words that mean there's little or no alcohol, or that the name is
    /// a food cooked with it.
    static let alcoholFreeKeywords = [
        "alkoholfri", "alkoholfritt", "alkoholfria", "alcohol free", "non alcoholic", "lättöl", "0 0", "zero",
        "vinäger", "vinegar", "vinbär", "vindruvor", "druvor", "ölbröd", "sås", "sauce", "gryta", "stew", "marinad", "glass",
        "rumrussin", "kaka", "tårta", "cake", "ginger", "ingefära",
    ]

    /// The alcoholic drink a logged name describes, matched on whole
    /// words; the longest match wins, so "gin och tonic" is a drink.
    static func drink(named name: String) -> Drink? {
        let words = " " + String(name.lowercased().map { $0.isLetter || $0.isNumber || $0 == "&" ? $0 : " " }) + " "
        func mentions(_ keyword: String) -> Bool { words.contains(" \(keyword) ") }
        guard !alcoholFreeKeywords.contains(where: mentions) else { return nil }
        let matches = Drink.allCases.enumerated().compactMap { rank, drink in
            drink.keywords.filter(mentions).map(\.count).max().map { (drink: drink, length: $0, rank: rank) }
        }
        return matches.min { $0.length == $1.length ? $0.rank < $1.rank : $0.length > $1.length }?.drink
    }

    /// Grams of alcohol in a logged drink of `millilitres`, or a usual serving.
    static func grams(in drink: Drink, millilitres: Double?) -> Double {
        let volume = millilitres.flatMap { $0 > 0 ? $0 : nil } ?? drink.usualMillilitres
        return volume * drink.strength * gramsPerMillilitre
    }
}
