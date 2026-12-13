import Observation
import UIKit

/// Keeps the tables the user photographed: the moments as one JSON file
/// and each dish's cut-out as a PNG beside it, in Documents.
///
/// On-device only, like progress photos. The diary entries the dishes
/// logged sync as usual; on another device a table's dishes still count,
/// they just draw as plain plates.
@MainActor @Observable
final class TableMomentStore {
    static let shared = TableMomentStore()

    /// Where a keep is up to, for the "Adding 2 of 4 dishes…" pill.
    struct Progress: Equatable {
        enum Outcome: Equatable { case done, failed }
        let total: Int
        /// When the dishes were logged, so the pill can name a past day.
        let date: Date
        var saved = 0
        var outcome: Outcome?
    }

    /// What the last keep added, so its pill can offer Undo.
    private struct KeptTable {
        let entries: [MealEntry]
        let momentID: UUID
    }

    /// What the review screen hands over when the user taps Keep.
    struct Draft {
        struct Dish {
            let entry: MealEntry
            let kind: DishKind
            let sticker: UIImage
        }
        /// Set when adding to a table already on file.
        var momentID: UUID?
        let date: Date
        let category: MealCategory
        let dishes: [Dish]
    }

    private(set) var moments: [TableMoment] = []
    private(set) var progress: Progress?

    /// The table whose diary write failed. Its dishes and reads cost an
    /// AI scan and can't be re-made, so the toast offers to retry it.
    @ObservationIgnored private var failedDraft: Draft?
    private var lastKept: KeptTable?

    /// True while the pill of the last keep can still take it back.
    var canUndoLastKeep: Bool { lastKept != nil }

    /// Cut-outs are drawn at most ~200 pt across; stored any larger they
    /// are only decode cost.
    static let stickerMaxEdge: CGFloat = 640

    @ObservationIgnored private let directory: URL?
    @ObservationIgnored private let stickers = NSCache<NSString, UIImage>()

    init(directory: URL? = TableMomentStore.defaultDirectory) {
        self.directory = directory
        moments = load()
    }

    nonisolated static var defaultDirectory: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("TableMoments", isDirectory: true)
    }

    // MARK: - Reading

    func moment(id: UUID) -> TableMoment? {
        moments.first { $0.id == id }
    }

    func moments(on day: Date, calendar: Calendar = .current) -> [TableMoment] {
        moments.filter { calendar.isDate($0.date, inSameDayAs: day) }.sorted { $0.date < $1.date }
    }

    /// The cut-out, read from disk on a cache miss. For callers that need
    /// it synchronously (physics, the share image, the dish sheet); view
    /// bodies use `cachedSticker(for:)` and `loadStickers(for:)`.
    func sticker(for dish: TableDish) -> UIImage? {
        if let cached = cachedSticker(for: dish) { return cached }
        guard let filename = dish.stickerFilename,
              let url = directory?.appendingPathComponent(filename),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        stickers.setObject(image, forKey: filename as NSString)
        return image
    }

    /// The cut-out if it is already in memory. Never touches the disk, so
    /// a view body can call it on every render.
    func cachedSticker(for dish: TableDish) -> UIImage? {
        guard let filename = dish.stickerFilename else { return nil }
        return stickers.object(forKey: filename as NSString)
    }

    /// Reads and decodes the dishes' cut-outs off the main thread and
    /// caches them, keyed by dish id, so a table's first render doesn't
    /// decode every PNG on main.
    func loadStickers(for dishes: [TableDish]) async -> [UUID: UIImage] {
        var loaded: [UUID: UIImage] = [:]
        for dish in dishes {
            if let cached = cachedSticker(for: dish) {
                loaded[dish.id] = cached
                continue
            }
            guard let filename = dish.stickerFilename, let url = directory?.appendingPathComponent(filename) else { continue }
            let image = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: url.path)?.preparingForDisplay()
            }.value
            guard let image else { continue }
            stickers.setObject(image, forKey: filename as NSString)
            loaded[dish.id] = image
        }
        return loaded
    }

    /// The cut-out of the dish a diary entry logged, if a table scan made
    /// it; the diary row then shows the dish that was on the table.
    func sticker(forEntry entryID: UUID) async -> UIImage? {
        for moment in moments {
            guard let dish = moment.dishes.first(where: { $0.id == entryID }) else { continue }
            return await loadStickers(for: [dish])[entryID]
        }
        return nil
    }

    // MARK: - Writing

    /// Logs the dishes, then writes their cut-outs one by one so the pill
    /// can count them in. The diary write comes first: if it fails nothing
    /// was eaten on paper, and no orphan stickers are left behind.
    func keep(_ draft: Draft, in dataStore: DataStore) async {
        guard !draft.dishes.isEmpty else { return }
        progress = Progress(total: draft.dishes.count, date: draft.date)
        failedDraft = nil
        lastKept = nil
        do {
            try dataStore.commitScannedMeals(draft.dishes.map(\.entry))
        } catch {
            AppLog.persistence.error("Table keep failed: \(error.localizedDescription, privacy: .public)")
            failedDraft = draft
            progress?.outcome = .failed
            Haptics.error()
            return
        }
        var dishes: [TableDish] = []
        for dish in draft.dishes {
            let filename = await writeSticker(dish.sticker)
            dishes.append(TableDish(
                id: dish.entry.id, name: dish.entry.name, kind: dish.kind, stickerFilename: filename,
                calories: dish.entry.calories, proteinG: dish.entry.proteinG
            ))
            progress?.saved += 1
        }
        let momentID: UUID
        if let id = draft.momentID, let index = moments.firstIndex(where: { $0.id == id }) {
            moments[index].dishes += dishes
            momentID = id
        } else {
            let moment = TableMoment(date: draft.date, category: draft.category, dishes: dishes)
            moments.append(moment)
            momentID = moment.id
        }
        persist()
        lastKept = KeptTable(entries: draft.dishes.map(\.entry), momentID: momentID)
        progress?.outcome = .done
        Haptics.success()
    }

    func retryFailedKeep(in dataStore: DataStore) async {
        guard let draft = failedDraft else { return }
        await keep(draft, in: dataStore)
    }

    /// Takes the last kept table back off the diary and the table: an
    /// accidental keep (a swipe-down keeps) would otherwise mean removing
    /// every plate by hand. A table this keep only added to stays with
    /// its earlier dishes. False when the diary write failed.
    @discardableResult
    func undoLastKeep(in dataStore: DataStore) -> Bool {
        guard let kept = lastKept else { return false }
        do {
            try dataStore.commitScannedMeals(kept.entries, undo: true)
        } catch {
            AppLog.persistence.error("Table undo failed: \(error.localizedDescription, privacy: .public)")
            Haptics.error()
            return false
        }
        for entry in kept.entries {
            remove(dishID: entry.id, from: kept.momentID)
        }
        lastKept = nil
        progress = nil
        return true
    }

    /// Hides the pill, and gives up on a failed table.
    func clearProgress() {
        progress = nil
        failedDraft = nil
        lastKept = nil
    }

    func update(_ moment: TableMoment) {
        guard let index = moments.firstIndex(where: { $0.id == moment.id }) else { return }
        moments[index] = moment
        persist()
    }

    /// Takes a dish off its table. The caller unlogs the diary entry; a
    /// table with nothing left on it goes too.
    func remove(dishID: UUID, from momentID: UUID) {
        guard let index = moments.firstIndex(where: { $0.id == momentID }) else { return }
        if let filename = moments[index].dishes.first(where: { $0.id == dishID })?.stickerFilename {
            deleteFile(filename)
        }
        moments[index].dishes.removeAll { $0.id == dishID }
        if moments[index].dishes.isEmpty { moments.remove(at: index) }
        persist()
    }

    /// Drops the plate whose diary entry was deleted, wherever it sits,
    /// so its cut-out doesn't outlive the meal.
    func removeDish(id: UUID) {
        guard let moment = moments.first(where: { $0.dishes.contains { $0.id == id } }) else { return }
        remove(dishID: id, from: moment.id)
    }

    /// A backup's tables, merged by `DeviceLocalBackup`. The backup carries
    /// no cut-outs: a dish whose PNG isn't on this device draws as a plain
    /// plate, as `sticker(for:)` already does for a missing file.
    func restore(_ restored: [TableMoment]) {
        moments = restored
        persist()
    }

    /// "Delete all data" — cut-outs are photos of the user's meals and
    /// must not survive an erase.
    func deleteAll() {
        moments = []
        progress = nil
        failedDraft = nil
        lastKept = nil
        stickers.removeAllObjects()
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    // MARK: - Disk

    private var momentsURL: URL? { directory?.appendingPathComponent("moments.json") }

    private func load() -> [TableMoment] {
        guard let url = momentsURL, let data = try? Data(contentsOf: url) else { return [] }
        do {
            return try JSONDecoder().decode([TableMoment].self, from: data)
        } catch {
            AppLog.persistence.error("Table moments unreadable: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func persist() {
        guard let url = momentsURL, ensureDirectory() else { return }
        do {
            try JSONEncoder().encode(moments).write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            AppLog.persistence.error("Table moments not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func writeSticker(_ image: UIImage) async -> String? {
        guard let directory, ensureDirectory() else { return nil }
        let filename = "dish-\(UUID().uuidString).png"
        let url = directory.appendingPathComponent(filename)
        let stored = Self.downscaled(image)
        let written = await Task.detached(priority: .utility) { () -> Bool in
            guard let data = stored.pngData() else { return false }
            return (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil
        }.value
        guard written else { return nil }
        stickers.setObject(stored, forKey: filename as NSString)
        return filename
    }

    private func deleteFile(_ filename: String) {
        stickers.removeObject(forKey: filename as NSString)
        guard let url = directory?.appendingPathComponent(filename) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func ensureDirectory() -> Bool {
        guard let directory else { return false }
        if FileManager.default.fileExists(atPath: directory.path) { return true }
        return (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil
    }

    private static func downscaled(_ image: UIImage) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let longest = max(pixelWidth, pixelHeight)
        guard longest > stickerMaxEdge else { return image }
        let ratio = stickerMaxEdge / longest
        let target = CGSize(width: (pixelWidth * ratio).rounded(), height: (pixelHeight * ratio).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
