import XCTest
@testable import Peptide

@MainActor
final class MealPhotoStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MealPhotoStoreTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func photo(width: CGFloat = 1200, height: CGFloat = 900) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    func test_keptPhoto_isTheEntrysPicture_afterARelaunch() async {
        let id = UUID()
        await MealPhotoStore(directory: directory).keep(photo(), for: id)

        let reopened = MealPhotoStore(directory: directory)
        let loaded = await reopened.loadPhoto(for: id)

        XCTAssertNotNil(loaded)
        let longest = max((loaded?.size.width ?? 0) * (loaded?.scale ?? 1), (loaded?.size.height ?? 0) * (loaded?.scale ?? 1))
        XCTAssertLessThanOrEqual(longest, MealPhotoStore.maxEdge)
    }

    func test_otherEntry_hasNoPhoto() async {
        let store = MealPhotoStore(directory: directory)
        await store.keep(photo(), for: UUID())

        let other = await store.loadPhoto(for: UUID())

        XCTAssertNil(other)
    }

    func test_removedEntry_losesItsPhoto_onDiskToo() async {
        let id = UUID()
        let store = MealPhotoStore(directory: directory)
        await store.keep(photo(), for: id)

        store.remove(entryID: id)

        let afterRemove = await store.loadPhoto(for: id)
        let afterRelaunch = await MealPhotoStore(directory: directory).loadPhoto(for: id)
        XCTAssertNil(afterRemove)
        XCTAssertNil(afterRelaunch)
    }

    func test_undoneDelete_getsItsPhotoBack() async {
        let id = UUID()
        let store = MealPhotoStore(directory: directory)
        await store.keep(photo(), for: id)

        store.remove(entryID: id)
        store.restore(entryID: id)

        let restored = await store.loadPhoto(for: id)
        XCTAssertNotNil(restored)
    }

    func test_deletedPhoto_isGoneAfterARelaunch_evenWithoutUndo() async {
        let id = UUID()
        let store = MealPhotoStore(directory: directory)
        await store.keep(photo(), for: id)
        store.remove(entryID: id)

        let reopened = MealPhotoStore(directory: directory)
        reopened.restore(entryID: id)

        let afterRelaunch = await reopened.loadPhoto(for: id)
        XCTAssertNil(afterRelaunch)
    }

    func test_deleteAll_erasesEveryPhoto() async {
        let id = UUID()
        let store = MealPhotoStore(directory: directory)
        await store.keep(photo(), for: id)

        store.deleteAll()

        let afterRelaunch = await MealPhotoStore(directory: directory).loadPhoto(for: id)
        XCTAssertNil(afterRelaunch)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
