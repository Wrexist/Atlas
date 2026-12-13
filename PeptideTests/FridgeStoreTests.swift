import XCTest
@testable import Peptide

@MainActor
final class FridgeStoreTests: XCTestCase {
    private var directory: URL!

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(day: Int = 29, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
    }

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FridgeStoreTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func test_add_savesTheProductAndSurvivesARelaunch() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Mjölk", pantryKey: "milk"), count: 2, expiresOn: date(day: 5), now: date(), calendar: calendar)

        let reopened = FridgeStore(directory: directory)

        XCTAssertEqual(reopened.items.count, 1)
        XCTAssertEqual(reopened.items.first?.count, 2)
        XCTAssertEqual(reopened.products.first?.name, "Mjölk")
    }

    func test_reAddingTheSameProduct_reusesTheSavedOneAndLearnsItsShelfLife() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Mjölk", brand: "Arla"), expiresOn: date(day: 31, hour: 0), now: date(day: 24), calendar: calendar)
        store.add(FridgeProduct(name: "mjölk", brand: "arla"), expiresOn: date(day: 31, hour: 0), now: date(day: 29), calendar: calendar)

        XCTAssertEqual(store.products.count, 1)
        XCTAssertEqual(store.products.first?.shelfLife(in: .fridge), 2)
        XCTAssertEqual(store.items.count, 1, "same product, same day, same place stacks")
        XCTAssertEqual(store.items.first?.count, 2)
    }

    func test_barcode_identifiesAProductOverItsName() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Yoghurt", barcode: "7310865004703"), now: date(), calendar: calendar)
        store.add(FridgeProduct(name: "Yoghurt", barcode: "7310865000000"), now: date(), calendar: calendar)

        XCTAssertEqual(store.products.count, 2)
    }

    func test_useOne_decrementsThenRemovesButKeepsTheProductSaved() {
        let store = FridgeStore(directory: directory)
        let item = store.add(FridgeProduct(name: "Ägg"), count: 2, now: date(), calendar: calendar)

        store.useOne(item.id)
        XCTAssertEqual(store.items.first?.count, 1)
        store.useOne(item.id)

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(store.products.count, 1)
    }

    func test_apply_thenPutBack_restoresWhatALoggedMealTook() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Kyckling", pantryKey: "chicken", amount: "500 g"), count: 1, expiresOn: date(day: 31), now: date(), calendar: calendar)
        store.add(FridgeProduct(name: "Grädde", pantryKey: "cream", amount: "200 ml"), count: 1, expiresOn: date(day: 30), now: date(), calendar: calendar)
        let before = store.items
        let needs: [FridgeDeductEngine.Need] = [
            .init(match: .pantryKey("chicken"), grams: 150), .init(match: .pantryKey("cream"), grams: 200),
        ]

        XCTAssertEqual(store.take(needs, eatenOn: date(day: 28), now: date(), calendar: calendar), [], "a meal filled in for yesterday")
        XCTAssertEqual(store.items, before)

        let taken = store.take(needs, eatenOn: date(hour: 8), now: date(), calendar: calendar)
        XCTAssertEqual(store.items.count, 1, "the cream is used up")
        XCTAssertEqual(store.items.first?.openLeft ?? 0, 350, accuracy: 0.01)

        store.putBack(taken)
        XCTAssertEqual(Set(store.items), Set(before))
    }

    func test_putBack_afterThrowingOut_restoresTheRowWithItsUseBy() {
        let store = FridgeStore(directory: directory)
        let item = store.add(FridgeProduct(name: "Mjölk"), count: 2, expiresOn: date(day: 31), now: date(), calendar: calendar)

        store.remove(item.id)
        store.putBack([item])

        XCTAssertEqual(store.items, [item])
        XCTAssertEqual(FridgeStore(directory: directory).items.first?.expiresOn, item.expiresOn)
    }

    func test_putBack_afterUsingOneOfSeveral_restoresTheCount() {
        let store = FridgeStore(directory: directory)
        let item = store.add(FridgeProduct(name: "Ägg"), count: 3, now: date(), calendar: calendar)

        store.useOne(item.id)
        store.putBack([item])

        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.count, 3)
    }

    func test_putBack_afterTheProductWasForgotten_doesNothing() {
        let store = FridgeStore(directory: directory)
        let item = store.add(FridgeProduct(name: "Ost"), now: date(), calendar: calendar)

        store.forget(item.productID)
        store.putBack([item])

        XCTAssertTrue(store.items.isEmpty)
    }

    func test_forget_dropsTheProductAndWhatIsLeftOfIt() {
        let store = FridgeStore(directory: directory)
        let item = store.add(FridgeProduct(name: "Ost"), now: date(), calendar: calendar)

        store.forget(item.productID)

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.products.isEmpty)
    }

    func test_addWithPhoto_isCachedAtOnceAndLoadsFromDiskAfterRelaunch() async throws {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Smör"), photo: UIImage(systemName: "star"), now: date(), calendar: calendar)
        let product = try XCTUnwrap(store.products.first)
        XCTAssertNotNil(store.cachedPhoto(for: product), "the row draws the new photo before the PNG is written")

        await store.photoWritesSettled()

        let relaunched = FridgeStore(directory: directory)
        let reloaded = try XCTUnwrap(relaunched.products.first)
        XCTAssertNil(relaunched.cachedPhoto(for: reloaded))
        let loaded = await relaunched.loadPhoto(for: reloaded)
        XCTAssertNotNil(loaded)
        XCTAssertNotNil(relaunched.cachedPhoto(for: reloaded))
    }

    func test_photoWriteFails_hasPhotoIsClearedAgain() async throws {
        // A plain file where the directory should be: every write under it fails.
        try Data().write(to: directory)
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Smör"), photo: UIImage(systemName: "star"), now: date(), calendar: calendar)
        XCTAssertEqual(store.products.first?.hasPhoto, true)

        await store.photoWritesSettled()

        let product = try XCTUnwrap(store.products.first)
        XCTAssertFalse(product.hasPhoto)
        XCTAssertNil(store.cachedPhoto(for: product))
    }

    func test_twoQuickPhotoUpdates_leaveTheNewerPhotoOnDisk() async throws {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Smör"), now: date(), calendar: calendar)
        let product = try XCTUnwrap(store.products.first)

        store.update(product, photo: solidImage(side: 40))
        store.update(product, photo: solidImage(side: 20))
        await store.photoWritesSettled()

        let file = directory.appendingPathComponent("product-\(product.id.uuidString).png")
        let onDisk = try XCTUnwrap(UIImage(contentsOfFile: file.path))
        XCTAssertEqual(onDisk.size.width * onDisk.scale, 20)
    }

    func test_forgetWhilePhotoIsWriting_leavesNoOrphanFile() async throws {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Smör"), photo: solidImage(side: 20), now: date(), calendar: calendar)
        let product = try XCTUnwrap(store.products.first)

        store.forget(product.id)
        await store.photoWritesSettled()

        let file = directory.appendingPathComponent("product-\(product.id.uuidString).png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func test_deleteAll_leavesNothingOnDisk() async {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Smör"), photo: UIImage(systemName: "star"), now: date(), calendar: calendar)

        store.deleteAll()
        await store.photoWritesSettled()

        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertTrue(FridgeStore(directory: directory).products.isEmpty)
    }

    private func solidImage(side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    func test_pantry_countsTheFridgeAsAtHomeWithoutATick() {
        let defaults = UserDefaults(suiteName: "FridgeStoreTests.pantry")!
        defaults.removePersistentDomain(forName: "FridgeStoreTests.pantry")
        let pantry = PantryStore(defaults: defaults, fridgeKeys: { ["milk"] })

        pantry.toggle("milk")

        XCTAssertTrue(pantry.has("milk"))
        XCTAssertTrue(pantry.isInFridge("milk"))
        XCTAssertTrue(pantry.manualKeys.isEmpty, "a fridge-held ingredient isn't ticked by hand")
    }

    func test_shelfLife_learnedInTheFreezer_doesNotDateTheFridge() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Mjölk"), place: .freezer, expiresOn: date(day: 31, hour: 0), now: date(), calendar: calendar)

        let product = store.products.first

        XCTAssertEqual(product?.shelfLife(in: .freezer), 2)
        XCTAssertNil(product?.shelfLife(in: .fridge))
    }

    func test_shelfLife_savedBeforePerPlace_countsForTheProductsPlaceOnly() {
        let product = FridgeProduct(name: "Mjölk", place: .fridge, shelfDays: 7)

        XCTAssertEqual(product.shelfLife(in: .fridge), 7)
        XCTAssertNil(product.shelfLife(in: .freezer))
    }

    func test_addingAScan_putsEveryItemIn() {
        let store = FridgeStore(directory: directory)

        store.add([
            FridgeStore.Addition(product: FridgeProduct(name: "Ost"), count: 2),
            FridgeStore.Addition(product: FridgeProduct(name: "Smör"), place: .pantry),
        ], now: date(), calendar: calendar)

        let reopened = FridgeStore(directory: directory)
        XCTAssertEqual(reopened.items.count, 2)
        XCTAssertEqual(reopened.items.first?.count, 2)
        XCTAssertEqual(reopened.items.last?.place, .pantry)
    }

    func test_add_storesTheUseByDayAtNoon() {
        let store = FridgeStore(directory: directory)

        let item = store.add(FridgeProduct(name: "Ägg"), expiresOn: date(day: 31, hour: 0), now: date(), calendar: calendar)

        XCTAssertEqual(item.expiresOn, date(day: 31, hour: 12))
    }

    func test_movingALegacyProductWithADate_keepsItsShelfLifeInTheOldPlace() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Mjölk", place: .fridge, shelfDays: 7), now: date(day: 20), calendar: calendar)
        var moved = store.products[0]
        moved.place = .freezer

        store.add(moved, place: .freezer, expiresOn: date(day: 31, hour: 0), now: date(), calendar: calendar)

        let product = store.products.first
        XCTAssertEqual(store.products.count, 1)
        XCTAssertEqual(product?.shelfLife(in: .fridge), 7)
        XCTAssertEqual(product?.shelfLife(in: .freezer), 2)
    }

    func test_movingALegacyProductWithoutADate_keepsItsShelfLifeOutOfTheNewPlace() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Mjölk", place: .fridge, shelfDays: 7), now: date(day: 20), calendar: calendar)
        var moved = store.products[0]
        moved.place = .freezer

        store.add(moved, place: .freezer, now: date(), calendar: calendar)

        let product = store.products.first
        XCTAssertEqual(product?.shelfLife(in: .fridge), 7)
        XCTAssertNil(product?.shelfLife(in: .freezer))
    }

    func test_typedProductWithoutBarcode_matchesTheSavedBarcodedOneAndKeepsItsBarcode() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Mjölk", brand: "Arla", barcode: "7310865004703"), now: date(day: 20), calendar: calendar)

        store.add(FridgeProduct(name: "mjolk", brand: "arla"), now: date(), calendar: calendar)

        XCTAssertEqual(store.products.count, 1)
        XCTAssertEqual(store.products.first?.barcode, "7310865004703")
        XCTAssertEqual(store.items.first?.count, 2)
    }

    func test_savedWithoutBarcode_thenScannedWithOne_isTheSameProduct() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Smör"), now: date(day: 20), calendar: calendar)

        store.add(FridgeProduct(name: "Smör", barcode: "7310865000000"), now: date(), calendar: calendar)

        XCTAssertEqual(store.products.count, 1)
        XCTAssertEqual(store.products.first?.barcode, "7310865000000")
    }

    func test_saveProduct_forAnEditedRow_leavesTheOldProductAlone() {
        let store = FridgeStore(directory: directory)
        let milk = store.add(FridgeProduct(name: "Mjölk", barcode: "111"), now: date(), calendar: calendar)

        let oat = store.saveProduct(FridgeProduct(name: "Havredryck", barcode: "222"), place: .fridge, now: date(), calendar: calendar)

        XCTAssertNotEqual(oat.id, milk.productID)
        XCTAssertEqual(store.products.count, 2)
        XCTAssertEqual(store.products.first { $0.id == milk.productID }?.name, "Mjölk")
        XCTAssertEqual(store.items.count, 1, "saving a product puts nothing in")
    }

    func test_useOne_ofSeveral_dropsTheOpenedPackage() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Mjölk", amount: "1 l"), count: 2, now: date(), calendar: calendar)
        var opened = store.items[0]
        opened.openLeft = 300
        store.update(opened, calendar: calendar)

        store.useOne(opened.id)

        XCTAssertEqual(store.items.first?.count, 1)
        XCTAssertNil(store.items.first?.openLeft)
    }

    func test_removeSeveral_thenPutBack_restoresEveryRow() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Feta"), now: date(), calendar: calendar)
        store.add(FridgeProduct(name: "Oliver"), now: date(), calendar: calendar)
        let before = store.items

        store.remove(before.map(\.id))
        XCTAssertTrue(store.items.isEmpty)

        store.putBack(before)
        XCTAssertEqual(Set(store.items.map(\.id)), Set(before.map(\.id)))
    }

    func test_openLeft_survivesARelaunch() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Kvarg", amount: "500 g"), now: date(), calendar: calendar)
        var opened = store.items[0]
        opened.openLeft = 125
        store.update(opened, calendar: calendar)

        XCTAssertEqual(FridgeStore(directory: directory).items.first?.openLeft, 125)
    }

    func test_resizingAProduct_startsItsOpenedRowsWhole() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Kvarg", amount: "500 g"), now: date(), calendar: calendar)
        var opened = store.items[0]
        opened.openLeft = 125
        store.update(opened, calendar: calendar)
        var product = store.products[0]
        product.amount = "1 kg"

        store.update(product)

        XCTAssertNil(store.items.first?.openLeft)
    }

    func test_reAddingTheSameProduct_keepsTheOpenedPackage() {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Mjölk", amount: "1 l"), expiresOn: date(day: 5), now: date(), calendar: calendar)
        var opened = store.items[0]
        opened.openLeft = 300
        store.update(opened, calendar: calendar)

        store.add(FridgeProduct(name: "Mjölk", amount: "1 l"), expiresOn: date(day: 5), now: date(), calendar: calendar)

        XCTAssertEqual(store.items.first?.count, 2)
        XCTAssertEqual(store.items.first?.openLeft, 300)
    }

    // MARK: - Locked device

    private var contentsURL: URL { directory.appendingPathComponent("fridge.json") }

    /// A store opened while the phone is locked: fridge.json is there but
    /// every read fails until `isLocked` is set to false.
    private final class Lock {
        var isLocked = true
    }

    private func lockedStore(_ lock: Lock) -> FridgeStore {
        FridgeStore(directory: directory, read: { url in
            if lock.isLocked { throw CocoaError(.fileReadNoPermission) }
            return try Data(contentsOf: url)
        })
    }

    func test_fileUnreadableWhileLocked_isNotLoaded() {
        FridgeStore(directory: directory).add(FridgeProduct(name: "Mjölk"), count: 2, now: date(), calendar: calendar)

        let store = lockedStore(Lock())

        XCTAssertFalse(store.isLoaded)
        XCTAssertTrue(store.items.isEmpty)
    }

    func test_changeWhileFileUnreadable_neverOverwritesTheFile() throws {
        FridgeStore(directory: directory).add(FridgeProduct(name: "Mjölk"), count: 2, now: date(), calendar: calendar)
        let saved = try Data(contentsOf: contentsURL)
        let store = lockedStore(Lock())

        store.add(FridgeProduct(name: "Ägg"), now: date(), calendar: calendar)
        store.remove(store.items.map(\.id))

        XCTAssertEqual(try Data(contentsOf: contentsURL), saved)
    }

    func test_reloadAfterUnlock_readsTheRealFridge() {
        FridgeStore(directory: directory).add(FridgeProduct(name: "Mjölk"), count: 2, now: date(), calendar: calendar)
        let lock = Lock()
        let store = lockedStore(lock)

        lock.isLocked = false
        store.reloadIfUnreadable()

        XCTAssertTrue(store.isLoaded)
        XCTAssertEqual(store.items.first?.count, 2)
        XCTAssertEqual(store.products.map(\.name), ["Mjölk"])
    }

    func test_firstChangeAfterUnlock_keepsWhatWasAlreadyIn() {
        FridgeStore(directory: directory).add(FridgeProduct(name: "Mjölk"), now: date(), calendar: calendar)
        let lock = Lock()
        let store = lockedStore(lock)

        lock.isLocked = false
        store.add(FridgeProduct(name: "Ägg"), now: date(), calendar: calendar)

        let reopened = FridgeStore(directory: directory)
        XCTAssertEqual(Set(reopened.products.map(\.name)), ["Mjölk", "Ägg"])
        XCTAssertEqual(reopened.items.count, 2)
    }

    func test_noFileYet_loadsEmptyAndSaves() {
        let store = FridgeStore(directory: directory, read: { _ in throw CocoaError(.fileReadNoPermission) })

        XCTAssertTrue(store.isLoaded)
        store.add(FridgeProduct(name: "Mjölk"), now: date(), calendar: calendar)
        XCTAssertEqual(FridgeStore(directory: directory).items.count, 1)
    }

    func test_fileWithOneDamagedItem_keepsTheRestAndSetsTheFileAside() throws {
        let store = FridgeStore(directory: directory)
        store.add(FridgeProduct(name: "Mjölk"), now: date(), calendar: calendar)
        store.add(FridgeProduct(name: "Ägg"), now: date(), calendar: calendar)
        let saved = try Data(contentsOf: contentsURL)
        var contents = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        var items = try XCTUnwrap(contents["items"] as? [[String: Any]])
        items[0]["id"] = "not-a-uuid"
        contents["items"] = items
        let damaged = try JSONSerialization.data(withJSONObject: contents)
        try damaged.write(to: contentsURL)

        let reopened = FridgeStore(directory: directory)

        XCTAssertEqual(reopened.products.count, 2)
        XCTAssertEqual(reopened.items.map(\.id), [store.items[1].id])
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("fridge.corrupt.json")), damaged)
    }
}
