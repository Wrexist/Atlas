import XCTest
import UIKit
@testable import Peptide

final class MealPhotoAndWordsTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func photo(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    func test_savedMealPhoto_readsBackSmall_fromAFreshStore() throws {
        let id = UUID()
        MealPhotoStore(directory: directory).save(photo(width: 1200, height: 900), for: [id])

        let read = try XCTUnwrap(MealPhotoStore(directory: directory).photo(for: id), "survives a relaunch")
        XCTAssertLessThanOrEqual(max(read.size.width * read.scale, read.size.height * read.scale),
                                 MealPhotoStore.maxPixelSize + 1)
    }

    func test_mealWithoutPhoto_hasNone_andRemovedPhotoIsGone() {
        let store = MealPhotoStore(directory: directory)
        let id = UUID()
        XCTAssertNil(store.photo(for: id))

        store.save(photo(width: 40, height: 40), for: [id])
        store.remove([id])
        XCTAssertNil(MealPhotoStore(directory: directory).photo(for: id))
    }

    func test_foodNamesBySize_putsTheMostCaloriesFirst() {
        func food(_ name: String, grams: Double) -> MealFoodComponent {
            MealFoodComponent(
                id: name, name: name, grams: grams, servingGrams: nil, servingLabel: nil,
                per100g: ScannedProduct.Nutriments(calories: 250, proteinG: 10, carbsG: 20, fatG: 12, fiberG: nil, sugarsG: nil),
                sourceID: nil
            )
        }
        let entry = MealEntry(date: Date(), category: .lunch, name: "Meal deal", calories: 900,
                              proteinG: 30, carbsG: 90, fatG: 40, source: .photo,
                              components: [food("Dip", grams: 25), food("Cheeseburger", grams: 160), food("Fries", grams: 110)])
        XCTAssertEqual(entry.foodNamesBySize, ["Cheeseburger", "Fries", "Dip"])
    }

    func test_dictation_addsWhatWasSaid_afterWhatWasTyped() {
        XCTAssertEqual(SpeechDictation.joined("Two eggs,", " and a coffee "), "Two eggs, and a coffee")
        XCTAssertEqual(SpeechDictation.joined("", "Dubbel cheeseburgare"), "Dubbel cheeseburgare")
        XCTAssertEqual(SpeechDictation.joined("Fanta", ""), "Fanta")
    }
}
