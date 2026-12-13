import XCTest
@testable import Peptide

final class FoodMentionEngineTests: XCTestCase {

    private typealias Engine = FoodMentionEngine
    private let sv = Locale(identifier: "sv_SE")
    private let en = Locale(identifier: "en_US")

    func test_swedishAnswer_findsFoodsInOrderWithAmounts() {
        let answer = "Ät **200 g kycklingfilé** till lunch, en burk keso som kvällsmål och 2 dl grekisk yoghurt."

        let mentions = Engine.mentions(in: answer, locale: sv)

        XCTAssertEqual(mentions.map(\.name), ["Kycklingfilé", "Keso", "Grekisk yoghurt"])
        XCTAssertEqual(mentions.first?.quantity, ShoppingQuantity(grams: 200))
        XCTAssertEqual(mentions.last?.quantity, ShoppingQuantity(millilitres: 200))
        XCTAssertTrue(mentions[1].quantity.isEmpty)
    }

    func test_swedishEndingsAndCompoundsStillMatch() {
        let mentions = Engine.mentions(in: "Steka laxen i smör och servera räkorna med matlagningsgrädde.", locale: sv)

        XCTAssertEqual(Set(mentions.map(\.id)), ["salmon", "butter", "shrimp", "cream"])
    }

    func test_longerTermWins_andEachFoodOnce() {
        let mentions = Engine.mentions(in: "Grekisk yoghurt eller vanlig yoghurt, och mer grekisk yoghurt.", locale: sv)

        XCTAssertEqual(mentions.map(\.id), ["greek-yogurt", "yogurt"])
    }

    func test_englishLocale_namesInEnglish() {
        let mentions = Engine.mentions(in: "Add 150g salmon and 3 eggs.", locale: en)

        XCTAssertEqual(mentions.map(\.name), ["Salmon fillet", "Eggs"])
        XCTAssertEqual(mentions.first?.quantity, ShoppingQuantity(grams: 150))
        XCTAssertEqual(mentions.last?.quantity, ShoppingQuantity(pieces: 3))
    }

    func test_amountAcrossLinkingWord_isKept() {
        let english = Engine.mentions(in: "Have 200 g of salmon tonight.", locale: en)
        let swedish = Engine.mentions(in: "Ta 2 dl av grädden.", locale: sv)

        XCTAssertEqual(english.first?.quantity, ShoppingQuantity(grams: 200))
        XCTAssertEqual(swedish.first?.quantity, ShoppingQuantity(millilitres: 200))
    }

    func test_answerWithoutFood_offersNothing() {
        let answer = "Sov 8 timmar, håll rutinen och träna tre dagar i veckan. Frukost är valfritt."

        XCTAssertTrue(Engine.mentions(in: answer, locale: sv).isEmpty)
    }

    func test_englishAnswer_swedishEndingOnEnglishWord_doesNotMatch() {
        XCTAssertTrue(Engine.mentions(in: "Your resting heart rate has risen.", locale: en).isEmpty)
        XCTAssertTrue(Engine.mentions(in: "HRV has risen this week.", locale: en).isEmpty)
    }

    func test_englishAnswer_compoundEndingInFood_doesNotMatch() {
        XCTAssertTrue(Engine.mentions(in: "Try some pineapple.", locale: en).isEmpty)
    }

    func test_omega6_doesNotOfferOmega3() {
        XCTAssertTrue(Engine.mentions(in: "Too much omega-6 is the issue.", locale: en).isEmpty)
        XCTAssertEqual(Engine.mentions(in: "Add omega-3 daily.", locale: en).map(\.id), ["omega-3"])
    }

    func test_englishPlural_stillMatches() {
        XCTAssertEqual(Engine.mentions(in: "Add two steaks.", locale: en).map(\.id), ["beef"])
    }

    func test_wordsThatOnlyStartLikeAFood_doNotMatch() {
        XCTAssertTrue(Engine.mentions(in: "Ostron och codes.", locale: sv).isEmpty)
    }
}
