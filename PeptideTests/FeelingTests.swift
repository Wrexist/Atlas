import XCTest
@testable import Peptide

@MainActor
final class FeelingTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    private var morning: Date {
        stockholm.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 8))!
    }

    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("feelings-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: fileURL)
        super.tearDown()
    }

    // MARK: - Vocabulary

    func test_allCases_eightDistinctNamedWords() {
        XCTAssertEqual(Feeling.allCases.count, 8)
        let titles = Feeling.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, 8)
        XCTAssertFalse(titles.contains(where: \.isEmpty))
    }

    func test_rawValues_areStableStorageKeys() {
        XCTAssertEqual(Feeling.allCases.map(\.rawValue), ["calm", "content", "grateful", "excited", "drained", "stressed", "irritated", "sad"])
    }

    // MARK: - When the words show

    func test_showsWordsUpfront_moodThreeOrLower_true() {
        XCTAssertTrue(Feeling.showsWordsUpfront(mood: 1))
        XCTAssertTrue(Feeling.showsWordsUpfront(mood: 3))
    }

    func test_showsWordsUpfront_moodFourOrHigher_false() {
        XCTAssertFalse(Feeling.showsWordsUpfront(mood: 4))
        XCTAssertFalse(Feeling.showsWordsUpfront(mood: 5))
    }

    // MARK: - Selection

    func test_toggled_thirdWord_replacesTheOldest() {
        let two = Feeling.toggled(.stressed, in: Feeling.toggled(.drained, in: []))
        XCTAssertEqual(Feeling.toggled(.calm, in: two), [.stressed, .calm])
    }

    func test_toggled_pickedWord_isTakenAway() {
        XCTAssertEqual(Feeling.toggled(.sad, in: [.sad, .calm]), [.calm])
    }

    func test_decoded_unknownWord_isLeftOut() {
        XCTAssertEqual(Feeling.decoded(["calm", "wistful", "sad"]), [.calm, .sad])
        XCTAssertEqual(Feeling.decoded(nil), [])
    }

    // MARK: - Storage

    func test_journalEntry_writtenBeforeFeelings_decodesWithNone() throws {
        let json = #"[{"id":"\#(UUID().uuidString)","day":0,"dayKey":"2026-12-16","mood":2,"note":""}]"#
        let entries = try JSONDecoder().decode([HealthJournalEntry].self, from: Data(json.utf8))
        XCTAssertNil(entries.first?.feelings)
    }

    func test_setFeelings_dayWithoutEntry_addsOneWithTheCheckInMood() {
        let store = HealthJournalStore(fileURL: fileURL)
        store.setFeelings([.drained, .stressed], mood: .low, on: morning, calendar: stockholm)

        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.entries.first?.mood, .low)
        XCTAssertEqual(store.entries.first?.feelings, ["drained", "stressed"])
        XCTAssertEqual(HealthJournalStore(fileURL: fileURL).entries.first?.feelings, ["drained", "stressed"])
    }

    func test_setFeelings_cleared_keepsTheDaysNote() {
        let store = HealthJournalStore(fileURL: fileURL)
        store.save(mood: .okay, note: "Long day", on: morning, calendar: stockholm)
        store.setFeelings([.calm], mood: .okay, on: morning, calendar: stockholm)
        store.setFeelings([], mood: .okay, on: morning, calendar: stockholm)

        XCTAssertNil(store.entries.first?.feelings)
        XCTAssertEqual(store.entries.first?.note, "Long day")
    }

    func test_setFeelings_noneOnAnEmptyDay_writesNothing() {
        let store = HealthJournalStore(fileURL: fileURL)
        store.setFeelings([], mood: .good, on: morning, calendar: stockholm)
        XCTAssertTrue(store.entries.isEmpty)
    }
}
