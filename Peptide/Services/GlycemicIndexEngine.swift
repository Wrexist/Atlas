import Foundation

/// How fast a food's carbohydrate reaches the blood, from its name: white
/// rice and potatoes fast, pasta and bananas in between, oats, beans,
/// fruit and dairy slow. Lets the energy model's sugar dip follow what
/// was actually eaten instead of one share for every carb.
///
/// Classes follow the international glycaemic index tables (Atkinson,
/// Foster-Powell & Brand-Miller 2008, Diabetes Care 31:2281; 2021 update,
/// Am J Clin Nutr 114:1625): high ≥70, medium 56–69, low ≤55. Names are
/// matched on whole words in Swedish and English, so "gris" is not rice.
enum GlycemicIndexEngine {

    enum Speed: CaseIterable {
        case fast, medium, slow

        /// Share of the carbohydrate counted as fast in the energy model.
        var fastShare: Double {
            switch self {
            case .fast: 0.8
            case .medium: 0.55
            case .slow: 0.35
            }
        }

        var keywords: [String] {
            switch self {
            case .fast:
                [
                    "ris", "rice", "jasminris", "risgrynsgröt", "rice pudding",
                    "potatis", "potato", "potatoes", "potatismos", "mos", "mashed potatoes", "klyftpotatis",
                    "vitt bröd", "white bread", "baguette", "toast", "rostbröd", "bagel", "fralla", "frallor",
                    "cornflakes", "corn flakes", "puffat ris", "riskakor", "rice cakes", "godis", "candy", "gummies",
                    "sportdryck", "sports drink", "gatorade", "powerade", "vattenmelon", "watermelon",
                    "druvsocker", "glucose", "crackers", "våfflor", "waffles",
                    "fullkornsbröd", "wholemeal bread", "whole wheat bread",
                ]
            case .medium:
                [
                    "basmatiris", "basmati", "pommes", "fries", "läsk", "soda", "soft drink", "saft",
                    "couscous", "kex", "pannkakor", "pancakes",
                    "hamburgerbröd", "bun", "rågbröd", "rye bread", "knäckebröd", "crispbread",
                    "ananas", "pineapple", "melon", "russin", "raisins",
                    "pizza", "honung", "honey", "socker", "sugar", "müsli", "muesli", "granola",
                    "sötpotatis", "sweet potato",
                    "fullkornsris", "brown rice", "brunt ris",
                ]
            case .slow:
                [
                    "pasta", "spaghetti", "makaroner", "penne", "fusilli", "lasagne", "lasagna",
                    "nudlar", "noodles", "ramen", "risnudlar", "rice noodles", "tortilla", "wrap", "sushi",
                    "juice", "apelsinjuice", "orange juice", "äppeljuice", "apple juice", "dadlar", "dates", "mango",
                    "bulgur", "majs", "corn", "ice cream", "choklad", "chocolate",
                    "havregryn", "havre", "oats", "gröt", "havregrynsgröt", "porridge", "banan", "banana", "oatmeal", "overnight oats", "linser", "lentils", "bönor", "beans",
                    "kidneybönor", "kikärtor", "chickpeas", "hummus", "ärtor", "peas", "quinoa",
                    "äpple", "apple", "päron", "pear", "apelsin", "orange", "clementin", "mandarin", "kiwi", "persika", "peach",
                    "bär", "berries", "blåbär", "blueberries", "jordgubbar", "strawberries", "hallon", "raspberries",
                    "mjölk", "milk", "yoghurt", "yogurt", "kvarg", "quark", "keso", "cottage cheese", "fil", "filmjölk", "skyr",
                    "nötter", "nuts", "mandlar", "almonds", "mörk choklad", "dark chocolate", "grönsaker", "vegetables", "sallad", "salad",
                ]
            }
        }
    }

    /// The speed a food name describes, or nil when it names none. The
    /// longest match wins, so "brown rice" beats "rice".
    static func speed(of name: String) -> Speed? {
        let words = " " + String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }) + " "
        let matches = Speed.allCases.flatMap { speed in
            speed.keywords.filter { words.contains(" \($0) ") }.map { (speed: speed, length: $0.count) }
        }
        return matches.max { $0.length < $1.length }?.speed
    }

    /// Grams of fast carbohydrate in a meal from its parts' names, or nil
    /// when no part is recognised and the model's mixed-meal share fits
    /// better. Unrecognised parts count at `defaultShare`.
    static func fastCarbs(parts: [(name: String, carbsG: Double)], defaultShare: Double) -> Double? {
        let matched = parts.map { (part: $0, speed: speed(of: $0.name)) }
        guard matched.contains(where: { $0.speed != nil }) else { return nil }
        return matched.reduce(0) { total, item in
            total + item.part.carbsG * (item.speed?.fastShare ?? defaultShare)
        }
    }
}
