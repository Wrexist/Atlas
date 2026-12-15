import SwiftUI

/// The picture a food gets when it has no product photo: a studio photo
/// of what it is (`Assets.xcassets/Foods`, see tools/food-images), read
/// from its name in English or Swedish, on a tile in a matching colour.
/// Every food in the library, the diary and the scanners then has an
/// image, not a grey box.
struct FoodArtwork: Equatable {
    /// Asset id; the image is `food-<image>`.
    let image: String
    let tint: Color

    /// A food nothing names: a neutral glyph, never a photo of some other
    /// food. A McFlurry drawn as chicken and rice says something false; a
    /// plain fork and knife only says "a food".
    static let fallback = FoodArtwork(image: "", tint: AppColor.accentPrimary)
    /// A plated meal, for a recipe whose ingredients name nothing.
    static let plate = FoodArtwork(image: "meal", tint: AppColor.accentPrimary)
    /// A drink nothing else names: a plain can, never a plate of food.
    static let drinkFallback = FoodArtwork(image: "energy-drink", tint: AppColor.accentPrimary)
    /// A packaged product nothing else names: a grocery bag, not a meal.
    static let packagedFallback = FoodArtwork(image: "groceries", tint: AppColor.success)

    var assetName: String { "food-" + image }
    var isNeutral: Bool { image.isEmpty }

    static func match(_ name: String) -> FoodArtwork {
        firstMatch(in: [name], pool: catalog) ?? fallback
    }

    /// A scanned product's picture: its name first, then its brand,
    /// then its Open Food Facts categories from the most specific one.
    /// A name that only says a flavour ("Cookies & Cream", "Jordgubb")
    /// gives way to a brand that makes one kind of thing, so a Barebells
    /// bar stays a protein bar, and ice-cream and ready-meal brands
    /// always decide. A drink only ever gets a drink picture,
    /// so NOCCO "Ramonade FOCUS" can't become a plate of food.
    static func match(_ product: ScannedProduct, name: String? = nil) -> FoodArtwork {
        let isDrink = product.isDrink == true
        let pool = isDrink ? drinkCatalog : catalog
        let byName = firstMatch(in: [name ?? product.name], pool: pool)
        let byBrand = product.brand.flatMap { firstMatch(in: [$0], pool: pool) }
        let brandDecides = byBrand.map { brandKinds.contains($0.image) } ?? false
        if let byName, !brandDecides, byBrand == nil || !flavours.contains(byName.image) { return byName }
        if let byBrand { return byBrand }
        let categories = (product.categories ?? []).reversed().map(categoryText)
        let isPackaged = product.brand != nil || !categories.isEmpty
        return firstMatch(in: categories, pool: pool)
            ?? (isDrink ? drinkFallback : isPackaged ? packagedFallback : fallback)
    }

    /// Brands of ice cream and ready meals name the product better than
    /// its name: GB Glace "Sandwich" is ice cream, Dafgårds "Lasagne" a
    /// ready meal.
    private static let brandKinds: Set<String> = ["ice-cream", "meal"]

    /// Pictures a product name often means only as its taste.
    private static let flavours: Set<String> = [
        "chocolate", "cookie", "candy", "berries", "banana", "apple", "orange", "grapes", "tropical-fruit", "onion",
    ]

    /// Per text, a phrase that starts it ("corn flakes", "taco sauce")
    /// says the most and wins. Otherwise every word's own food and every
    /// phrase later in the text is a candidate and the most specific
    /// catalog entry wins, so in "Chocolate milk" chocolate beats milk
    /// and in "Grilled salmon with sweet potato" the salmon names it.
    private static func firstMatch(in texts: [String], pool: [Entry]) -> FoodArtwork? {
        for text in texts {
            let lowered = text.lowercased()
            let words = lowered.split(whereSeparator: { !$0.isLetter }).map(String.init)
            let phrases = pool.indices.filter { pool[$0].keywords.contains { $0.contains(" ") && lowered.contains($0) } }
            let leading = phrases.filter { pool[$0].keywords.contains { $0.contains(" ") && lowered.hasPrefix($0) } }
            // A word inside a matched phrase ("milkshake" in "protein
            // milkshake") is that phrase's, so it doesn't compete with it.
            let phraseWords = Set(phrases.flatMap { index in
                pool[index].keywords.filter { $0.contains(" ") && lowered.contains($0) }.flatMap { $0.split(separator: " ").map(String.init) }
            })
            let looseWords = words.filter { !phraseWords.contains($0) }
            let candidates = leading.isEmpty ? phrases + looseWords.compactMap { entryIndex(for: $0, in: pool) } : leading
            if let best = candidates.min() { return FoodArtwork(image: pool[best].image, tint: pool[best].tint) }
        }
        return nil
    }

    /// A Swedish compound names its food last, so the longest keyword a
    /// word ends with wins ("jordgubbsyoghurt" is yoghurt, "pannkakor"
    /// pancakes, not cookies); failing that, the first keyword it starts
    /// with ("kycklingfilé" is chicken, "bananer" banana). Short keywords
    /// ("te", "ost", "ris") and ones marked with a leading "=" must be
    /// the whole word, so they don't fire inside "toast", "pris" or
    /// "vattenmelon".
    private static func entryIndex(for word: String, in pool: [Entry]) -> Int? {
        var ending: (index: Int, length: Int)?
        var starting: Int?
        for (index, entry) in pool.enumerated() {
            for keyword in entry.keywords where !keyword.contains(" ") {
                if keyword.hasPrefix("=") || keyword.count <= 3 {
                    let whole = keyword.hasPrefix("=") ? String(keyword.dropFirst()) : keyword
                    if word == whole, whole.count > (ending?.length ?? 0) { ending = (index, whole.count) }
                } else if word.hasSuffix(keyword), keyword.count > (ending?.length ?? 0) {
                    ending = (index, keyword.count)
                } else if starting == nil, word.hasPrefix(keyword) {
                    starting = index
                }
            }
        }
        return ending?.index ?? starting
    }

    /// "en:energy-drinks" reads as "energy drinks".
    private static func categoryText(_ tag: String) -> String {
        String(tag.split(separator: ":").last ?? Substring(tag)).replacingOccurrences(of: "-", with: " ")
    }

    private struct Entry {
        let image: String
        let tint: Color
        let keywords: [String]
        let isDrink: Bool

        /// `keywords` is "|"-separated, so the catalog stays one flat
        /// literal the compiler can type-check quickly. Split once here;
        /// `catalog` is a static let, so this runs once per entry.
        init(image: String, tint: Color, keywords: String, drink: Bool = false) {
            self.image = image
            self.tint = tint
            self.keywords = keywords.split(separator: "|").map(String.init)
            self.isDrink = drink
        }
    }

    /// Most specific first: "chocolate milk" is chocolate, "fish burger"
    /// is a burger. Brands only where they make one kind of thing.
    private static let catalog: [Entry] = [
        Entry(image: "energy-drink", tint: AppColor.accentPrimary,
              keywords: "nocco|celsius|red bull|redbull|monster energy|powerking|battery energy|energidryck|energy drink|energy drinks|pre workout|preworkout|=bcaa|clean drink|=monster", drink: true),
        Entry(image: "protein-bar", tint: AppColor.macroProtein,
              keywords: "barebells|proteinbar|protein bar|protein bars|proteinbars|quest bar|fulfil|grenade carb|nick's bar|=bars"),
        Entry(image: "granola-bar", tint: AppColor.macroCarbs,
              keywords: "müslibar|müslibars|granola bar|granola bars|cereal bar|cereal bars|nakd|nature valley|fruktstång|havrebar|energibar|energy bar|energy bars|nötbar|crunchy oats|nature valley"),
        Entry(image: "milkshake", tint: AppColor.macroWater,
              keywords: "milkshake|milkshakes|milk shake|mcshake", drink: true),
        Entry(image: "protein-shake", tint: AppColor.macroProtein,
              keywords: "protein shake|proteinshake|proteindryck|protein drink|whey|vassle|proteinpulver|protein powder|kasein|casein|=shake|=shakes|mådryck|recovery drink|gainer|gainomax|star nutrition|nupo|protein milkshake|proteinmilkshake", drink: true),
        Entry(image: "cereal", tint: AppColor.macroCarbs,
              keywords: "flingor|frukostflingor|cornflakes|müsli|muesli|granola|cereal|cereals|special k|weetabix|havrefras|kalaspuffar|breakfast cereals|crownfield|corn flakes|chokladflingor"),
        Entry(image: "nut-butter", tint: AppColor.macroFat,
              keywords: "jordnötssmör|peanut butter|peanut butters|nut butter|nut butters|mandelsmör|cashewsmör|nötsmör|tahini|nutella|nötkräm|hasselnötskräm"),
        Entry(image: "energy-balls", tint: AppColor.macroFat,
              keywords: "energiboll|energibollar|energy ball|energy balls|bliss balls|chokladboll|chokladbollar|dadelboll|dadelbollar|protein balls|proteinbollar|delicatoboll|delicato"),
        // Before candy: in "McFlurry Daim" or "Sundae kola" the sweet is the topping.
        Entry(image: "ice-cream", tint: AppColor.macroWater,
              keywords: "mcflurry|sundae|mcsundae|blizzard|softglass|mjukglassbägare|glassbägare|soft serve|ice cream|ice creams|vaniljglass|mjukglass|gräddglass|glasspinne|gelato|sorbet|glasstrut|piggelin|daloon glass|magnum|ben & jerry|lohilo|halo top|sia glass|hemglass|gb glace|lejonet & björnen|triumf glass|=glassbåt|isglass|nogger|daimstrut|sandwich glass|havreglass|=glassen|vaniljglass|glassbit"),
        Entry(image: "candy", tint: AppColor.destructive,
              keywords: "candy|candies|godis|gummy|gummies|bilar|ferrari|lakrits|licorice|sweets|skumgodis|geléhall|marshmallow|confectioner|bubs|malaco|haribo|gott & blandat|ahlgrens|bridgeblandning|polkagris|=godispåse|lösgodis|skulls|colaflaskor|cool cola|dumle|toffee|=kola|=kolor|sura"),
        Entry(image: "chocolate", tint: AppColor.macroFat,
              keywords: "chocolate|choklad|cocoa|kakao|marabou|snickers|twix|kitkat|daim|fin carré|fazer blue|geisha|kexchoklad|polly|sportlunch|japp|plopp|center|mjölkchoklad"),
        Entry(image: "pancakes", tint: AppColor.macroCarbs,
              keywords: "pannkakor|pannkaka|pannkak|pancake|plättar|våffl|waffle|crepe|crêpe|raggmunk|raggmunkar|potatisplättar"),
        Entry(image: "cookie", tint: AppColor.macroCarbs,
              keywords: "cookie|kaka|kakor|kex|biscuit|digestive|brownie|ballerina|singoalla|göteborgs|brago|marietta|mariekex|chokladbiskvi|havreflarn|=flarn|digestive|oreo|singoalla"),
        Entry(image: "cinnamon-bun", tint: AppColor.macroCarbs,
              keywords: "kanelbulle|kanelbullar|kardemummabulle|kardemummabullar|gifflar|=bulle|=bullar|cinnamon bun|cinnamon buns|cinnamon roll|cinnamon rolls|semla|semlor|vetebulle|lussekatt|lussekatter|lussebulle"),
        Entry(image: "pie", tint: AppColor.macroCarbs,
              keywords: "=paj|=pajer|quiche|=pie|=pies|äppelpaj|kycklingpaj|skinkpaj|ostpaj|broccolipaj|laxpaj|västerbottenpaj|smulpaj|pirog|piroger|savoury pies"),
        Entry(image: "cake", tint: AppColor.macroCarbs,
              keywords: "cake|cakes|tårta|bakelse|muffin|cheesecake|donut|munk|wienerbröd|croissant|pastries|pastry|kladdkaka|kladdkakor|chokladtårta|daimtårta|prinsesstårta|sockerkaka|morotskaka|mjuk kaka"),
        Entry(image: "popcorn", tint: AppColor.warning,
              keywords: "popcorn|popcorns|micropopcorn"),
        Entry(image: "chips", tint: AppColor.warning,
              keywords: "chips|crisps|snacks|nachos|ostbågar|estrella|olw|pringles|snack day|lay's|lays|maarud|taffel|sourcream chips|sourcream|sour cream & onion|sourcream & onion|cheese & onion|salt & vinäger|dill chips"),
        Entry(image: "seeds", tint: AppColor.macroFat,
              keywords: "seeds|frön|fröer|chiafrön|chia|linfrö|linfrön|pumpafrön|solrosfrön|sesamfrö|hampafrö|fröblandning|solroskärnor|pumpakärnor|kärnor"),
        Entry(image: "dried-fruit", tint: AppColor.warning,
              keywords: "torkad frukt|torkade|russin|raisin|raisins|dadlar|dadel|=dates|aprikoser torkade|torkade aprikoser|fikon|katrinplommon|tranbär torkade|dried fruit|dried fruits|fruktmix"),
        Entry(image: "nuts", tint: AppColor.macroFat,
              keywords: "nut|nuts|nöt|nötter|peanut|jordnöt|almond|mandel|cashew|walnut|valnöt"),
        Entry(image: "pizza", tint: AppColor.destructive, keywords: "pizza|pizzas|grandiosa|billys|ristorante|pizzabotten|calzone"),
        Entry(image: "burger", tint: AppColor.macroProtein, keywords: "burger|hamburgare|hamburger|burgare|burgers|hamburgers|big mac|bigmac|mcfeast|mcchicken|mcdouble|mcroyal|quarter pounder|whopper|filet-o-fish|filet o fish|mcfish|bacon king|cheeseburger|dubbel cheese|double cheese|cheese meny|cheese meal"),
        Entry(image: "kebab", tint: AppColor.macroProtein,
              keywords: "kebab|kebabrulle|kebabtallrik|gyros|shawarma|döner|doner"),
        Entry(image: "taco", tint: AppColor.warning, keywords: "taco|tacos|burrito|wrap|quesadilla|old el paso|santa maria|tortillabröd|tacoskal|tortilla|tortillas|tortillabröd"),
        Entry(image: "dumplings", tint: AppColor.macroCarbs, keywords: "gyoza|dumpling|dumplings"),
        Entry(image: "sushi", tint: AppColor.macroWater, keywords: "sushi|maki|nigiri|poke"),
        Entry(image: "sandwich", tint: AppColor.macroCarbs,
              keywords: "smörgås|smörgåsar|macka|mackor|sandwich|sandwiches|baguette med|toast skagen|panini"),
        Entry(image: "salad", tint: AppColor.success, keywords: "sallad|salad|salads|caesar|coleslaw"),
        Entry(image: "noodle-soup", tint: AppColor.macroCarbs, keywords: "nudelsoppa|ramen|noodle|noodles|nudlar|glassnudlar|pho"),
        Entry(image: "soup", tint: AppColor.warning,
              keywords: "soppa|soppor|soup|soups|buljong|tomatsoppa|ärtsoppa|gulaschsoppa|bisque|kantarellsoppa|potatissoppa"),
        Entry(image: "pasta", tint: AppColor.macroCarbs, keywords: "pasta|pastas|spaghetti|penne|lasagne|lasagna|makaroner|fusilli|tagliatelle|gnocchi|tortellini|combino|kungsörnen pasta|makaron"),
        Entry(image: "grains", tint: AppColor.macroCarbs,
              keywords: "quinoa|couscous|bulgur|matvete|=korn|pärlcouscous|grains|cereal grains|risoni|=hirs"),
        Entry(image: "rice", tint: AppColor.macroCarbs, keywords: "rice|rices|ris|risotto|basmati|jasminris|uncle ben"),
        Entry(image: "crispbread", tint: AppColor.macroCarbs,
              keywords: "knäcke|crispbread|crispbreads|wasa|leksands|riskak|rice cake|rice cakes|skorpor|skorpa|rusks|finn crisp|husman|sport knäcke|delikatess knäcke|riskakor|riskaka|krisprolls|krisproll"),
        // Before porridge: "havredryck" and "havregurt" start with "havre".
        Entry(image: "cottage-cheese", tint: AppColor.macroWater,
              keywords: "keso|cottage|cottage cheese|kesella|cottage cheeses"),
        Entry(image: "yogurt", tint: AppColor.macroWater,
              keywords: "yoghurt|yogurt|yogurts|kvarg|quark|filmjölk|skyr|=fil|kefir|havregurt|propud|pudding|lindahls|cream cheese|färskost|fermented milk products|yoggi|activia|=a-fil|=fil|långfil|mild yoghurt|turkisk yoghurt|grekisk yoghurt|vaniljyoghurt", drink: true),
        Entry(image: "oat-drink", tint: AppColor.macroCarbs,
              keywords: "oatly|havredryck|oat drink|oatmilk|oat milk|sojadryck|soy drink|soymilk|mandeldryck|almond drink|alpro|planti|plant based milk|plant based beverages|milk substitute|dairy substitutes", drink: true),
        Entry(image: "porridge", tint: AppColor.macroCarbs,
              keywords: "oat|oats|havre|havregryn|gröt|porridge|risifrutti|risgrynsgröt|grötris|risgryn|ris à la malta|havregrynsgröt|mannagryn|välling"),
        Entry(image: "bread", tint: AppColor.macroCarbs,
              keywords: "bread|breads|bröd|toast|bagel|limpa|fralla|frallor|baguette|pita|polarbröd|pågen|skogaholm|lantbröd|korvbröd|hamburgerbröd|bonjour"),
        Entry(image: "bacon", tint: AppColor.macroProtein, keywords: "bacon"),
        // Before chicken and beef: "kalkonpålägg", "rökt skinka".
        Entry(image: "nuggets", tint: AppColor.macroProtein,
              keywords: "nuggets|nugget|kycklingnuggets|schnitzel|panerad|panerade|chicken strips|crispy chicken|chicken tenders"),
        Entry(image: "cold-cuts", tint: AppColor.macroProtein,
              keywords: "pålägg|skinka|kokt skinka|salami|prosciutto|serrano|parma|rostbiff|kalkonbröst|kycklingpålägg|kalkonpålägg|leverpastej|pastej|medwurst|cold cuts|=ham|hams|sliced meats"),
        Entry(image: "hash", tint: AppColor.macroProtein,
              keywords: "pyttipanna|=pytt|biff à la lindström|=hash|korvstroganoff|stroganoff|pölsa"),
        Entry(image: "falafel", tint: AppColor.success,
              keywords: "falafel|falafels|bönbiff|bönbiffar|grönsaksbiff|grönsaksbiffar"),
        Entry(image: "tofu", tint: AppColor.success,
              keywords: "tofu|tempeh|quorn|sojabitar|oumph|vegobitar|anamma|hälsans kök|meat alternatives|meat analogues|vegan alternatives"),
        Entry(image: "mince", tint: AppColor.macroProtein,
              keywords: "köttfärs|nötfärs|blandfärs|fläskfärs|kycklingfärs|lammfärs|=färs|mince|minced|ground beef|minced meat|vegofärs|sojafärs|vegfärs"),
        Entry(image: "meatballs", tint: AppColor.macroProtein, keywords: "köttbullar|köttbulle|köttbull|meatball|meatballs|kycklingbull|biffar|järpar|vegobull|vegobullar|vegetariska bullar"),
        Entry(image: "sausage", tint: AppColor.macroProtein, keywords: "sausage|sausages|korv|hotdog|chorizo|falukorv|prinskorv|grillkorv|blodpudding|blodkorv|lithells|pärsons|grillkorv|wienerkorv|chorizo|kabanoss|bratwurst|isterband"),
        Entry(image: "chicken", tint: AppColor.macroProtein,
              keywords: "chicken|kyckling|karaage|turkey|kalkon|wings|poultry|poultries"),
        Entry(image: "beef", tint: AppColor.macroProtein,
              keywords: "beef|nötkött|biff|steak|meat|meats|kött|fläsk|pork|lamm|lamb|oxfilé|entrecote|entrecôte|ryggbiff|högrev|=fläskkarré|karré|kotlett|kotletter|pulled pork|fläskkotlett"),
        Entry(image: "herring", tint: AppColor.macroWater,
              keywords: "sill|sillar|inlagd sill|matjessill|senapssill|löksill|strömming|surströmming|herring|herrings"),
        Entry(image: "fish-fingers", tint: AppColor.macroWater,
              keywords: "fiskpinnar|fiskpinne|fish fingers|fish sticks|panerad fisk"),
        Entry(image: "tuna", tint: AppColor.macroWater,
              keywords: "tonfisk|tuna|tonfiskbitar|canned tuna|tunas"),
        Entry(image: "fish-roe", tint: AppColor.destructive,
              keywords: "kaviar|kalles|stenbitsrom|löjrom|=rom|cod roe|fish roe|roe spreads"),
        Entry(image: "fish", tint: AppColor.macroWater,
              keywords: "fish|fisk|salmon|lax|laxfilé|torsk|cod|makrill|mackerel|abba|seafood|abba|fiskbullar|fiskbulle|fiskgratäng|=fiskfilé"),
        Entry(image: "shrimp", tint: AppColor.warning, keywords: "shrimp|räkor|räka|prawn|prawns|scampi|skagenröra|skagen|räkröra|räksallad"),
        Entry(image: "egg", tint: AppColor.warning, keywords: "egg|eggs|ägg|äggröra|äggula|äggvita|omelett|omelette"),
        Entry(image: "cheese", tint: AppColor.warning,
              keywords: "cheese|cheeses|ost|ostar|cheddar|mozzarella|parmesan|brie|feta|halloumi|präst|västerbotten|grevé|herrgård|hushållsost|philadelphia|mjukost|räkost|skinkost|baconost|violife|smältost|ostskivor|ädelost|chèvre"),
        Entry(image: "butter", tint: AppColor.warning, keywords: "butter|smör|margarine|bregott|lätta|becel|flora|naturli|vegan block|växtbaserat smör|smörgåsmargarin"),
        Entry(image: "olive-oil", tint: AppColor.success, keywords: "olive|oliv|oil|oils|olja|rapsolja"),
        Entry(image: "sauce", tint: AppColor.warning,
              keywords: "sauce|sauces|sås|såser|dressing|dressings|bearnaise|béarnaise|majonnäs|mayonnaise|mayo|aioli|pesto|salsa|senap|mustard|hummus|tzatziki|dip|dipsås|johnny's|slotts|hellmann|heinz|=senap|ketchup|tomatketchup|taco sauce|tacosås|pastasås|tomatsås|currysås|gräddsås|grillsås|bbq sauce|vaniljsås|sweet chili|soja|sojasås|soy sauce"),
        Entry(image: "jam", tint: AppColor.destructive,
              keywords: "sylt|jam|jams|marmelad|marmalade|honung|honey|lingonsylt|fruktpålägg|spreads"),
        Entry(image: "iced-coffee", tint: AppColor.macroFat,
              keywords: "iskaffe|iced coffee|ice coffee|cold coffee|cold brew|frappé|frappe|frappuccino|starbucks|caffe latte|kaffedryck|coffee drinks|iced coffees", drink: true),
        Entry(image: "tea", tint: AppColor.success, keywords: "tea|teas|te|matcha|chai|iste|iced tea|lipton|twinings|clipper|=örtte|rooibos|kamomill", drink: true),
        Entry(image: "coffee", tint: AppColor.macroFat,
              keywords: "coffee|coffees|kaffe|latte|espresso|cappuccino|americano|flat white|zoégas|gevalia|löfbergs|lindvalls|arvid nordquist|=kaffekapslar|nescafé|nescafe|snabbkaffe|bryggkaffe|kaffebönor", drink: true),
        Entry(image: "cream", tint: AppColor.macroWater,
              keywords: "grädde|vispgrädde|matlagningsgrädde|kaffegrädde|crème fraiche|creme fraiche|crème fraîche|=cream|creams|sour cream|cooking cream|gräddfil|imat|havrefraiche|fraiche|matlagning|kokosmjölk|coconut milk"),
        Entry(image: "milk", tint: AppColor.macroWater,
              keywords: "milk|milks|mjölk|skummjölk|mellanmjölk|standardmjölk|lättmjölk|pucko|=pucko|o'boy|oboy|chokladmjölk|chokladdryck|choklad drink|=mjölkdryck", drink: true),
        Entry(image: "beer", tint: AppColor.warning, keywords: "beer|beers|öl|lager|ipa|cider|ciders|=pilsner|mariestads|norrlands|sofiero|falcon|pripps|spendrups|kopparberg|somersby|briska|lättöl|folköl|alkoholfri öl|heineken|carlsberg|corona|alkoholfri öl|=öl", drink: true),
        Entry(image: "wine", tint: AppColor.destructive, keywords: "wine|wines|vin|prosecco|champagne|pierre zéro|alkoholfritt vin|alkoholfritt|chardonnay|merlot|cabernet|=rosé|sauvignon|riesling|shiraz|tempranillo", drink: true),
        Entry(image: "sports-drink", tint: AppColor.macroWater,
              keywords: "powerade|gatorade|sportdryck|sports drink|sports drinks|isotonic|isotonisk|resorb|vätskeersättning|elektrolyt|electrolyte", drink: true),
        Entry(image: "smoothie", tint: AppColor.destructive,
              keywords: "smoothie|smoothies|smoothiebowl|innocent|froosh", drink: true),
        Entry(image: "juice", tint: AppColor.warning,
              keywords: "juice|juices|saft|nektar|nectar|nectars|festis|bravo|god morgon|fruit drink|solevita|proviva|=mer|brämhults|bonne|tropicana|fun light|zeroh|blåbärssoppa|nyponsoppa|fruktsoppa", drink: true),
        Entry(image: "water", tint: AppColor.macroWater,
              keywords: "=water|=waters|=vatten|mineralvatten|kolsyrat vatten|loka|ramlösa|bonaqua|vichy|spring water|mineral water|sparkling water|flavoured water|flavored water|carbonated water|imsdal|vitamin well|vitaminwell", drink: true),
        Entry(image: "soft-drink", tint: AppColor.accentPrimary,
              keywords: "soda|sodas|läsk|cola|coca|pepsi|sprite|fanta|zingo|trocadero|pommac|schweppes|7up|tonic|ginger ale|carbonated drinks|soft drinks|freeway|apotekarnes|=must|champis|sockerdricka|=dricka|julmust|påskmust|loka crush|=crush", drink: true),
        Entry(image: "berries", tint: AppColor.destructive,
              keywords: "strawberry|strawberries|jordgubb|jordgubbar|hallon|raspberry|raspberries|berry|berries|bär|blåbär|blueberry|blueberries|lingon"),
        Entry(image: "banana", tint: AppColor.warning, keywords: "banana|bananas|banan|bananer"),
        Entry(image: "apple", tint: AppColor.destructive, keywords: "apple|apples|äpple|äpplen|päron|pear|pears"),
        Entry(image: "orange", tint: AppColor.warning,
              keywords: "orange|oranges|apelsin|clementin|mandarin|citrus|lemon|citron|lime"),
        Entry(image: "grapes", tint: AppColor.metricSleep, keywords: "grape|grapes|druva|druvor"),
        Entry(image: "tropical-fruit", tint: AppColor.warning, keywords: "pineapple|ananas|mango|melon|watermelon|vattenmelon|kiwi"),
        Entry(image: "avocado", tint: AppColor.success, keywords: "avocado|avokado|guacamole"),
        Entry(image: "carrot", tint: AppColor.warning, keywords: "carrot|carrots|morot|morötter"),
        Entry(image: "tomato", tint: AppColor.destructive, keywords: "tomato|tomatoes|tomat|tomater|krossade"),
        Entry(image: "gratin", tint: AppColor.warning,
              keywords: "gratäng|potatisgratäng|gratin|gratins|potatisgratänger|janssons|janssons frestelse"),
        Entry(image: "fries", tint: AppColor.warning,
              keywords: "pommes|pommes frites|fries|french fries|curly fries|potatisstrips|klyftor med dipp|=frites"),
        Entry(image: "potato", tint: AppColor.macroCarbs,
              keywords: "potato|potatoes|potatis|mos|sweet potato|sötpotatis|rösti|klyftpotatis"),
        Entry(image: "mushrooms", tint: AppColor.macroFat,
              keywords: "svamp|svampar|champinjon|champinjoner|kantarell|kantareller|mushroom|mushrooms|portobello|shiitake|karljohan"),
        Entry(image: "onion", tint: AppColor.warning,
              keywords: "=lök|vitlök|rödlök|gul lök|purjolök|schalottenlök|stekt lök|rostad lök|onion|onions|garlic|shallot|shallots|=leek|leeks"),
        Entry(image: "corn", tint: AppColor.warning,
              keywords: "majs|majskolv|majskorn|sweetcorn|sweet corn|=corn|corn on the cob"),
        Entry(image: "beans", tint: AppColor.success,
              keywords: "bönor|beans|linser|lentils|kikärtor|kikärter|chickpeas|kidneybönor|svarta bönor|vita bönor|legumes|pulses|=ärtor|gröna ärtor|baked beans"),
        Entry(image: "pickles", tint: AppColor.success,
              keywords: "saltgurka|inlagd gurka|ättiksgurka|smörgåsgurka|pickles|pickled|cornichons|bostongurka|=pickles|jalapeños|jalapeno|rödbetor|rödbeta|inlagda rödbetor|silverlök"),
        Entry(image: "vegetables", tint: AppColor.success,
              keywords: "broccoli|kål|spinach|spenat|vegetable|vegetables|grönsak|grönsaker|kale|gurka|cucumber|paprika|wokgrönsaker"),
        Entry(image: "flour", tint: AppColor.macroCarbs,
              keywords: "=mjöl|vetemjöl|rågmjöl|dinkelmjöl|majsmjöl|grahamsmjöl|havremjöl|mandelmjöl|=flour|flours|=socker|strösocker|florsocker|farinsocker|rörsocker|=sugar|sugars|bakpulver|=jäst|vaniljsocker"),
        Entry(image: "meal", tint: AppColor.accentPrimary,
              keywords: "gooh|färdigrätt|färdigrätter|färdigmat|matlåda|matlådor|ready meal|ready meals|prepared meals|=meals|lunchlåda|dafgård|dafgårds|=dagens"),
        // Last: Swedish "glass" (ice cream) is also the English serving
        // word, so "Glass of milk" and "Glass noodles" match their food first.
        Entry(image: "ice-cream", tint: AppColor.macroWater, keywords: "=glass"),
    ]

    private static let drinkCatalog = catalog.filter(\.isDrink)

    /// Every asset id the catalog and fallbacks can show.
    static var allImages: Set<String> {
        Set(catalog.map(\.image) + [plate.image, drinkFallback.image, packagedFallback.image])
    }
}

/// A food's picture at a fixed size, always on the same neutral tile so a
/// list of foods reads as one set: the user's own photo of the meal, cut
/// out, when the diary entry was scanned from one; the product cut out of
/// its photo; the whole photo on a white card when Vision found no clean
/// edge; the plate of the library recipe it was logged from, else its
/// `FoodArtwork`.
///
/// A diary entry only remembers its barcode, so `barcode` looks the
/// product up in the scan cache for its packshot, and for its brand,
/// categories and drink flag when it has to fall back to artwork.
struct FoodThumbnail: View {
    let name: String
    let imageURL: URL?
    let barcode: String?
    let size: CGFloat
    /// The diary entry, whose own meal photo (or table-scan dish) wins.
    let entryID: UUID?
    /// The product in hand, when the caller has one.
    private let known: ScannedProduct?

    @State private var own: UIImage?
    @State private var photo: ProductPhoto?
    @State private var cached: ScannedProduct?

    init(name: String, imageURL: URL? = nil, barcode: String? = nil, entryID: UUID? = nil, size: CGFloat = 44) {
        self.init(name: name, imageURL: imageURL, barcode: barcode, entryID: entryID, size: size, known: nil)
    }

    /// A product in hand: its packshot, else artwork read from its name,
    /// brand, categories and whether it is a drink.
    init(product: ScannedProduct, size: CGFloat = 44) {
        self.init(name: product.name, imageURL: product.imageURL, barcode: nil, entryID: nil, size: size, known: product)
    }

    private init(name: String, imageURL: URL?, barcode: String?, entryID: UUID?, size: CGFloat, known: ScannedProduct?) {
        self.name = name
        self.imageURL = imageURL
        self.barcode = barcode
        self.entryID = entryID
        self.size = size
        self.known = known
        _own = State(initialValue: entryID.flatMap { MealPhotoStore.shared.cachedPhoto(for: $0) })
        _photo = State(initialValue: imageURL.flatMap(ProductPhotoStore.shared.cached))
    }

    private var product: ScannedProduct? { known ?? cached }

    var body: some View {
        Group {
            if let own {
                cutout(own)
            } else if let photo, photo.isCutout {
                cutout(photo.image)
            } else {
                tile
            }
        }
        .frame(width: size, height: size)
        .background { face }
        .clipShape(RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous))
        .appAnimation(AppAnimation.fadeIn, value: photo?.isCutout)
        .appAnimation(AppAnimation.fadeIn, value: own != nil)
        .task(id: [imageURL?.absoluteString, barcode, entryID?.uuidString]) {
            if let entryID {
                own = await MealPhotoStore.shared.loadPhoto(for: entryID)
                if own == nil { own = await TableMomentStore.shared.sticker(forEntry: entryID) }
                guard own == nil, !Task.isCancelled else { return }
            }
            if let barcode {
                cached = await BarcodeProductCache.shared.read(barcode: barcode)
            }
            guard let url = imageURL ?? product?.imageURL else {
                photo = nil
                return
            }
            let loaded = await ProductPhotoStore.shared.photo(for: url)
            // A shared load ignores this task's cancellation, so a
            // superseded URL could otherwise land after the current one.
            guard !Task.isCancelled else { return }
            photo = loaded
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var tile: some View {
        if let photo {
            packshot(photo.image)
        } else if let recipe = RecipeLibraryEngine.recipe(named: name) {
            RecipeCutout(recipe: recipe)
                .padding(size * 0.06)
        } else {
            artwork
        }
    }

    /// The product alone on the tile, as large as the frame allows; a
    /// contact shadow keeps a dark pack readable on the dark tile.
    private func cutout(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .accessibilityIgnoresInvertColors()
            .scaledToFit()
            .padding(size * 0.08)
            .appShadow(AppShadow.tileContact)
            .appShadow(AppShadow.tileDrop)
            .transition(.opacity)
    }

    /// A whole packshot comes on any background, so it gets a white card
    /// with a little margin.
    private func packshot(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .accessibilityIgnoresInvertColors()
            .scaledToFit()
            .padding(size * 0.1)
            .frame(width: size, height: size)
            .background { AppColor.onAccent }
            .transition(.opacity)
    }

    private var artwork: some View {
        let art = product.map { FoodArtwork.match($0, name: name) } ?? FoodArtwork.match(name)
        return FoodArtworkImage(artwork: art)
            .padding(size * 0.1)
            .frame(width: size, height: size)
    }

    /// The `IconTile` face: one quiet key for every food, rather than a
    /// colour per food that turned a diary into a patchwork.
    private var face: some View {
        LinearGradient(colors: [AppColor.tileTop, AppColor.tileBottom], startPoint: .top, endPoint: .bottom)
    }
}

/// A food's studio cut-out, or one quiet grey fork-and-knife glyph for a
/// food nothing names (or until the asset is in the catalog), so every
/// placeholder in a list looks the same.
struct FoodArtworkImage: View {
    let artwork: FoodArtwork

    var body: some View {
        if !artwork.isNeutral, let image = UIImage(named: artwork.assetName) {
            Image(uiImage: image)
                .resizable()
                .accessibilityIgnoresInvertColors()
                .scaledToFit()
        } else {
            // Half the tile, so it reads as a quiet placeholder beside
            // the photos rather than a loud icon.
            Image(systemName: "fork.knife")
                .resizable()
                .scaledToFit()
                .scaleEffect(0.5)
                .foregroundStyle(AppColor.textTertiary)
        }
    }
}
