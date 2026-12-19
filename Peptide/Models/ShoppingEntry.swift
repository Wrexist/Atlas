import Foundation

/// One thing put on the shopping list, from wherever it came: typed in,
/// this week's meal prep, "Plan my day", a recipe or an Ask Atlas answer.
/// Entries for the same food stay separate so each source can be undone
/// or refreshed on its own; `ShoppingListEngine` merges them into one row
/// for the store.
///
/// Device-local Codable state in `ShoppingListStore`: it is a trip to the
/// shop, and it has to work with no signal in the back of the store.
struct ShoppingEntry: Codable, Hashable, Identifiable, Sendable {
    enum Origin: Codable, Hashable, Sendable {
        case manual
        /// An ingredient of the week's prep dishes; kept in step with that
        /// week's plan by `ShoppingListEngine.syncingPrep`.
        case weeklyPrep(weekStart: Date)
        case mealPlan
        case recipe(id: String)
        case askAtlas
        /// A supplement on the user's list, shelved with health & supplements.
        case supplement(id: UUID)

        var isSupplement: Bool {
            if case .supplement = self { return true }
            return false
        }
    }

    let id: UUID
    var name: String
    /// The recipe library's ingredient key it counts as, so the fridge and
    /// "At home" ticks know it, and "kycklingfilé" from a chat answer
    /// merges with "chicken breast" from a recipe.
    var pantryKey: String?
    var quantity: ShoppingQuantity
    var origin: Origin
    let addedAt: Date
    var checkedAt: Date?
    /// On the list although the fridge or an "At home" tick says it's home.
    var buyAnyway: Bool
    /// What the fridge covered when this was added, so adding again counts
    /// that stock as spoken for. Nil when added without looking at home.
    var coveredByHome: ShoppingQuantity?

    init(
        id: UUID = UUID(),
        name: String,
        pantryKey: String? = nil,
        quantity: ShoppingQuantity = ShoppingQuantity(),
        origin: Origin,
        addedAt: Date = Date(),
        checkedAt: Date? = nil,
        buyAnyway: Bool = false,
        coveredByHome: ShoppingQuantity? = nil
    ) {
        self.id = id
        self.name = name
        self.pantryKey = pantryKey
        self.quantity = quantity
        self.origin = origin
        self.addedAt = addedAt
        self.checkedAt = checkedAt
        self.buyAnyway = buyAnyway
        self.coveredByHome = coveredByHome
    }

    var isChecked: Bool { checkedAt != nil }

    var isFromPrep: Bool {
        if case .weeklyPrep = origin { return true }
        return false
    }
}

/// How much to buy, kept per measure: grams and millilitres sum, pieces
/// ("2 st") sum, and a row asked for in two measures shows both.
struct ShoppingQuantity: Codable, Hashable, Sendable {
    var grams: Double = 0
    var millilitres: Double = 0
    var pieces: Double = 0

    var isEmpty: Bool { grams <= 0 && millilitres <= 0 && pieces <= 0 }

    static func += (lhs: inout Self, rhs: Self) {
        lhs = ShoppingQuantity(
            grams: lhs.grams + rhs.grams,
            millilitres: lhs.millilitres + rhs.millilitres,
            pieces: lhs.pieces + rhs.pieces
        )
    }

    static func + (lhs: Self, rhs: Self) -> Self {
        var sum = lhs
        sum += rhs
        return sum
    }

    init(grams: Double = 0, millilitres: Double = 0, pieces: Double = 0) {
        self.grams = Self.clean(grams)
        self.millilitres = Self.clean(millilitres)
        self.pieces = Self.clean(pieces)
    }

    /// One package of a fridge product, as its amount reads.
    init(package: FridgeAmountEngine.Package) {
        switch package.unit {
        case .gram: self.init(grams: package.size)
        case .millilitre: self.init(millilitres: package.size)
        case .piece: self.init(pieces: package.size)
        }
    }

    /// An amount in one of the grocery units ("2 dl", "1,5 kg", portions).
    init(amount: Double, unit: GroceryListEngine.Unit) {
        let base = amount * unit.toBase
        switch unit.measure {
        case .mass: self.init(grams: base)
        case .volume: self.init(millilitres: base)
        case .portions: self.init(pieces: base)
        }
    }

    private static func clean(_ value: Double) -> Double {
        value.isFinite && value > 0 ? value : 0
    }
}
