import Foundation
import CryptoKit

struct MealScanDraft: Codable, Equatable {
    var version = 1
    var items: [EditableFoodItem]
    var photo: Data?
    var date: Date
    var category: MealCategory
    var suggestedName: String?
    var name: String
    var combine: Bool
    var pendingEntries: [MealEntry] = []
    var undoRequested = false
    var accountIdentity: Data?
    var insight: ScanInsight?
    /// Nil in drafts saved before the flag existed.
    var categoryPickedByHand: Bool?
    /// What the log taught the scanner, so an Undo after a relaunch still
    /// takes it back. Nil in drafts saved before it was kept.
    var recordedCorrections: [ScanCorrectionMemory.Recorded]?
}

#if DEBUG
extension MealScanDraft {
    /// Only used by an explicit screenshot-mode launch; never sends a photo.
    static func reviewFixture() -> Self {
        if PackageScanFixture.isRequested {
            return Self(items: PackageScanFixture.scannedItems(), photo: nil, date: Date(), category: .breakfast,
                        suggestedName: "Yogurt bowl", name: "Yogurt bowl", combine: false)
        }
        let item = EditableFoodItem(from: .init(name: "Oats with berries", quantityLabel: "1 bowl",
            grams: 200, calories: 280, proteinG: 12, carbsG: 42, fatG: 7, confidence: 0.8))
        return Self(items: [item], photo: nil, date: Date(), category: .breakfast,
                    suggestedName: "Breakfast bowl", name: "Breakfast bowl", combine: true)
    }
}
#endif

@MainActor
final class MealScanDraftStore {
    static let shared = MealScanDraftStore(url: URL.applicationSupportDirectory
        .appending(path: "MealScanDraft", directoryHint: .isDirectory).appending(path: "review.json"))
    let url: URL
    private(set) var generation = UUID()
    private var lastSaved: MealScanDraft?
    init(url: URL) { self.url = url }
    func load() throws -> MealScanDraft? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let draft = try JSONDecoder().decode(MealScanDraft.self, from: Data(contentsOf: url))
        guard draft.version == 1, draft.accountIdentity == (try identity()) else { throw CocoaError(.coderReadCorrupt) }
        lastSaved = draft
        return draft
    }
    func save(_ draft: MealScanDraft) throws {
        var owned = draft
        owned.accountIdentity = try identity()
        guard owned != lastSaved else { return }
        var directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try JSONEncoder().encode(owned).write(to: url,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        lastSaved = owned
    }
    private func identity() throws -> Data? {
        guard let token = FileManager.default.ubiquityIdentityToken else { return nil }
        let data = try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false)
        return Data(SHA256.hash(data: data))
    }
    /// Logs the scan's pending meals, or takes them back out on Undo. A
    /// completed log also deletes the draft: left on disk it locks the
    /// camera behind "Unfinished meal scan", and resuming it offers a
    /// Retry that logs the same meal again. Throws only when the meals
    /// weren't committed; false means they were, but the draft stayed.
    @discardableResult
    func commit(_ entries: [MealEntry], undo: Bool, to dataStore: DataStore) throws -> Bool {
        try dataStore.commitScannedMeals(entries, undo: undo)
        guard !undo, !dataStore.isEphemeral else { return true }
        do {
            try discard()
            return true
        } catch {
            return false
        }
    }

    func discard() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        lastSaved = nil
    }
    func resetForAccountChange() {
        generation = UUID()
        do { try discard() } catch { AppLog.persistence.error("Could not remove meal scan draft") }
    }
}
