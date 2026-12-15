import XCTest
import UIKit
@testable import Peptide

final class FoodArtworkTests: XCTestCase {
    func test_candyBrand_getsCandy() {
        XCTAssertEqual(FoodArtwork.match("Ferrari Hallon").image, "candy")
    }

    func test_swedishCompound_matchesByWordStart() {
        XCTAssertEqual(FoodArtwork.match("Kycklingfilé").image, "chicken")
    }

    func test_swedishCompound_isNamedByItsLastPart() {
        XCTAssertEqual(FoodArtwork.match("Jordgubbsylt").image, "jam")
        XCTAssertEqual(FoodArtwork.match("Jordgubbsyoghurt").image, "yogurt")
        XCTAssertEqual(FoodArtwork.match("Apelsinjuice").image, "juice")
        XCTAssertEqual(FoodArtwork.match("Kycklingköttbullar").image, "meatballs")
        XCTAssertEqual(FoodArtwork.match("Pannkakor").image, "pancakes")
        XCTAssertEqual(FoodArtwork.match("Havrekakor").image, "cookie")
    }

    func test_shortKeyword_needsWholeWord() {
        XCTAssertEqual(FoodArtwork.match("Toast").image, "bread", "\"ost\" must not fire inside \"toast\"")
        XCTAssertEqual(FoodArtwork.match("Grön te").image, "tea")
    }

    func test_sideOrSauceLaterInName_doesNotNameTheDish() {
        XCTAssertEqual(FoodArtwork.match("Grilled salmon with sweet potato").image, "fish")
        XCTAssertEqual(FoodArtwork.match("Burger and french fries").image, "burger")
        XCTAssertNotEqual(FoodArtwork.match("Chicken and rice with sweet chili sauce").image, "sauce")
    }

    func test_leadingPhrase_stillWins() {
        XCTAssertEqual(FoodArtwork.match("Taco sauce").image, "sauce")
        XCTAssertEqual(FoodArtwork.match("Corn flakes").image, "cereal")
    }

    func test_specificBeatsGeneral() {
        XCTAssertEqual(FoodArtwork.match("Chocolate milk").image, "chocolate")
        XCTAssertEqual(FoodArtwork.match("Iced matcha latte").image, "tea")
    }

    func test_skimMilk_isMilk() {
        XCTAssertEqual(FoodArtwork.match("Skummjölk").image, "milk")
    }

    func test_glassAsServingOrNoodle_isNotIceCream() {
        XCTAssertEqual(FoodArtwork.match("Glass of milk").image, "milk")
        XCTAssertEqual(FoodArtwork.match("Glass noodles").image, "noodle-soup")
        XCTAssertEqual(FoodArtwork.match("Glassnudlar").image, "noodle-soup")
        XCTAssertEqual(FoodArtwork.match("Glass").image, "ice-cream")
    }

    func test_jasmineTea_isTea() {
        XCTAssertEqual(FoodArtwork.match("Jasmine tea").image, "tea")
        XCTAssertEqual(FoodArtwork.match("Jasminris").image, "rice")
    }

    func test_watermelon_isFruit() {
        XCTAssertEqual(FoodArtwork.match("Vattenmelon").image, "tropical-fruit")
        XCTAssertEqual(FoodArtwork.match("Kolsyrat vatten").image, "water")
    }

    func test_englishWatermelon_isFruit_whileWaterStaysWater() {
        XCTAssertEqual(FoodArtwork.match("Watermelon").image, "tropical-fruit")
        XCTAssertEqual(FoodArtwork.match("watermelon slices").image, "tropical-fruit")
        XCTAssertEqual(FoodArtwork.match("Sparkling water").image, "water")
    }

    func test_unknownFood_getsNeutralGlyph_notSomeOtherFood() {
        XCTAssertTrue(FoodArtwork.match("Xyz 123").isNeutral)
        XCTAssertTrue(FoodArtwork.match("Happy Meal").isNeutral)
    }

    func test_fastFood_getsItsOwnPicture() {
        XCTAssertEqual(FoodArtwork.match("Meal Deal Dubbel Cheeseburgare Mellan").image, "burger")
        XCTAssertEqual(FoodArtwork.match("Double Cheese meny").image, "burger")
        XCTAssertEqual(FoodArtwork.match("Big Mac meny").image, "burger")
        XCTAssertEqual(FoodArtwork.match("McFlurry med Smarties").image, "ice-cream")
        XCTAssertEqual(FoodArtwork.match("Sundae kola").image, "ice-cream")
        XCTAssertEqual(FoodArtwork.match("Chicken McNuggets 9 st").image, "nuggets")
        XCTAssertEqual(FoodArtwork.match("Pommes frites stor").image, "fries")
        XCTAssertEqual(FoodArtwork.match("Milkshake jordgubb").image, "milkshake")
    }

    func test_cheeseAlone_staysCheese() {
        XCTAssertEqual(FoodArtwork.match("Mozzarella cheese").image, "cheese")
        XCTAssertEqual(FoodArtwork.match("Kycklingstrips").image, "chicken")
    }
}

final class ScannedProductArtworkTests: XCTestCase {
    private func product(
        _ name: String, brand: String? = nil, isDrink: Bool = false, categories: [String]? = nil
    ) -> ScannedProduct {
        ScannedProduct(
            barcode: "7340131600000", name: name, brand: brand, imageURL: nil, servingSizeText: nil,
            servingGrams: nil, packageGrams: nil, per100g: .zero, nutriScore: nil, novaGroup: nil,
            fetchedAt: Date(timeIntervalSince1970: 0), isDrink: isDrink, categories: categories
        )
    }

    func test_noccoWithFlavourName_getsEnergyDrinkCan() {
        XCTAssertEqual(FoodArtwork.match(product("Ramonade FOCUS", brand: "NOCCO", isDrink: true)).image, "energy-drink")
        XCTAssertEqual(FoodArtwork.match(product("Mountain Blast", brand: "Powerade", isDrink: true)).image, "sports-drink")
    }

    func test_drinkNamedAfterAFruit_staysADrink() {
        XCTAssertEqual(FoodArtwork.match(product("Loka Päron", brand: "Loka", isDrink: true)).image, "water")
        XCTAssertEqual(FoodArtwork.match(product("Miami Strawberry", isDrink: true)).image, "energy-drink")
    }

    func test_brandThatMakesOneThing_beatsFlavourInName() {
        XCTAssertEqual(FoodArtwork.match(product("Cookies & Cream", brand: "Barebells")).image, "protein-bar")
    }

    func test_unnamedProduct_fallsBackToSpecificCategory() {
        let yogurt = product("Original", brand: "Fjällmejeriet", categories: ["en:dairies", "en:fermented-foods", "en:yogurts"])
        XCTAssertEqual(FoodArtwork.match(yogurt).image, "yogurt")
        let energy = product("Focus", categories: ["en:beverages", "en:carbonated-drinks", "en:energy-drinks"])
        XCTAssertEqual(FoodArtwork.match(energy).image, "energy-drink")
    }

    func test_unknownPackagedFood_getsGroceriesNotAMeal() {
        XCTAssertEqual(FoodArtwork.match(product("Xyz 123", brand: "ICA")), .packagedFallback)
        XCTAssertEqual(FoodArtwork.match(product("Xyz 123", isDrink: true)), .drinkFallback)
        XCTAssertEqual(FoodArtwork.match(product("Xyz 123")), .fallback)
    }

    func test_swedishStaples_getTheirOwnPicture() {
        XCTAssertEqual(FoodArtwork.match("Köttbullar").image, "meatballs")
        XCTAssertEqual(FoodArtwork.match("Kalkonpålägg").image, "cold-cuts")
        XCTAssertEqual(FoodArtwork.match("Havredryck").image, "oat-drink")
        XCTAssertEqual(FoodArtwork.match("Wasa Husman").image, "crispbread")
        XCTAssertEqual(FoodArtwork.match("Vaniljkvarg").image, "yogurt")
        XCTAssertEqual(FoodArtwork.match("Kaffe med mjölk").image, "coffee")
        XCTAssertEqual(FoodArtwork.match("Kardemummabullar").image, "cinnamon-bun")
        XCTAssertEqual(FoodArtwork.match("Matjessill").image, "herring")
        XCTAssertEqual(FoodArtwork.match("Pyttipanna").image, "hash")
        XCTAssertEqual(FoodArtwork.match("Vispgrädde").image, "cream")
        XCTAssertEqual(FoodArtwork.match("Jordnötssmör").image, "nut-butter")
        XCTAssertEqual(FoodArtwork.match("Kycklingnuggets").image, "nuggets")
        XCTAssertEqual(FoodArtwork.match("Ärtsoppa").image, "soup")
        XCTAssertEqual(FoodArtwork.match("Nudelsoppa").image, "noodle-soup")
    }

    /// Pictures with a prompt in tools/food-images/prompts.json that still
    /// wait for a local ComfyUI render. Until then they draw the neutral
    /// glyph. Rendering one must take it off this list, and a new catalog
    /// entry can't ship without either its asset or a place here.
    private static let awaitingRender: Set<String> = [
        "beans", "cereal", "cinnamon-bun", "cold-cuts", "corn", "cottage-cheese", "cream", "crispbread",
        "dried-fruit", "energy-balls", "energy-drink", "falafel", "fish-fingers", "fish-roe", "flour", "fries",
        "grains", "granola-bar", "gratin", "groceries", "hash", "herring", "iced-coffee", "jam", "juice",
        "kebab", "meatballs", "milkshake", "mince", "mushrooms", "nuggets", "nut-butter", "oat-drink", "onion",
        "pancakes", "pickles", "pie", "popcorn", "protein-bar", "protein-shake", "salad", "sandwich", "sauce",
        "seeds", "smoothie", "soup", "sports-drink", "tofu", "tuna", "yogurt"
    ]

    func test_everyCatalogPicture_isInTheAssetCatalog_orAwaitsItsRender() {
        let missing = Set(FoodArtwork.allImages.filter { UIImage(named: "food-" + $0) == nil })
        XCTAssertEqual(missing, Self.awaitingRender)
    }
}
