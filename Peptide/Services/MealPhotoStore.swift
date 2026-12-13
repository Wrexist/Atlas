import UIKit

/// The user's own photo of a meal, cut out, as that diary entry's picture.
/// A scanned McFlurry then shows the McFlurry that was eaten, not stock
/// art of something that only shares a word with it.
///
/// One PNG per entry id in Documents, on this device only, like the table
/// scan's dish cut-outs: on another device the entry draws its artwork.
@MainActor
final class MealPhotoStore {
    static let shared = MealPhotoStore()

    /// Drawn at most ~60 pt across in the diary; stored any larger it is
    /// only decode cost.
    static let maxEdge: CGFloat = 320

    private let directory: URL?
    private let photos = NSCache<NSString, UIImage>()
    /// Ids already looked for on disk without a file, so a diary of
    /// barcode and library foods doesn't stat a file per row per render.
    private var absent: Set<UUID> = []
    /// Ids whose cut-out is still being made, and ids removed meanwhile,
    /// so an Undo right after logging can't leave an orphan behind.
    private var pending: Set<UUID> = []
    private var removedWhilePending: Set<UUID> = []

    init(directory: URL? = MealPhotoStore.defaultDirectory) {
        self.directory = directory
        emptyTrash()
    }

    nonisolated static var defaultDirectory: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MealPhotos", isDirectory: true)
    }

    // MARK: - Reading

    /// The cut-out if it is already in memory. Never touches the disk, so
    /// a view body can call it on every render.
    func cachedPhoto(for entryID: UUID) -> UIImage? {
        photos.object(forKey: Self.key(entryID))
    }

    /// Reads and decodes the cut-out off the main thread, then caches it.
    func loadPhoto(for entryID: UUID) async -> UIImage? {
        if let cached = cachedPhoto(for: entryID) { return cached }
        guard !absent.contains(entryID), let url = fileURL(entryID) else { return nil }
        let image = await Task.detached(priority: .userInitiated) {
            UIImage(contentsOfFile: url.path)?.preparingForDisplay()
        }.value
        guard let image else {
            if !pending.contains(entryID) { absent.insert(entryID) }
            return nil
        }
        photos.setObject(image, forKey: Self.key(entryID))
        return image
    }

    // MARK: - Writing

    /// Cuts the meal out of the photo on-device and keeps it for the
    /// entry. Vision finding no clean edge still gives the photo on a
    /// rounded card, which beats any stock picture.
    func keep(_ photo: UIImage, for entryID: UUID) async {
        guard let url = fileURL(entryID), ensureDirectory() else { return }
        pending.insert(entryID)
        defer { pending.remove(entryID) }
        guard let lifted = await FridgeLiftEngine.liftSingle(from: photo) else { return }
        let stored = Self.downscaled(lifted)
        let written = await Task.detached(priority: .utility) { () -> Bool in
            guard let data = stored.pngData() else { return false }
            return (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil
        }.value
        if removedWhilePending.remove(entryID) != nil {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard written else { return }
        absent.remove(entryID)
        photos.setObject(stored, forKey: Self.key(entryID))
    }

    /// Takes the photo off an entry that was deleted or undone. It waits
    /// in the trash until the next launch, so a delete's Undo can put it
    /// back; then it goes, since it is a picture of the user's meal and
    /// must not outlive it.
    func remove(entryID: UUID) {
        if pending.contains(entryID) { removedWhilePending.insert(entryID) }
        photos.removeObject(forKey: Self.key(entryID))
        absent.insert(entryID)
        guard let url = fileURL(entryID), let trash = trashURL(entryID) else { return }
        try? FileManager.default.removeItem(at: trash)
        try? FileManager.default.moveItem(at: url, to: trash)
    }

    /// The deleted entry came back (Undo), and so does its photo.
    func restore(entryID: UUID) {
        guard let url = fileURL(entryID), let trash = trashURL(entryID),
              (try? FileManager.default.moveItem(at: trash, to: url)) != nil else { return }
        absent.remove(entryID)
    }

    /// "Delete all data".
    func deleteAll() {
        photos.removeAllObjects()
        absent = []
        removedWhilePending.formUnion(pending)
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    // MARK: - Disk

    private func fileURL(_ entryID: UUID) -> URL? {
        directory?.appendingPathComponent("meal-\(entryID.uuidString).png")
    }

    private func trashURL(_ entryID: UUID) -> URL? {
        directory?.appendingPathComponent("trash-\(entryID.uuidString).png")
    }

    private func emptyTrash() {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return }
        for file in files where file.lastPathComponent.hasPrefix("trash-") {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func key(_ entryID: UUID) -> NSString {
        entryID.uuidString as NSString
    }

    private func ensureDirectory() -> Bool {
        guard let directory else { return false }
        if FileManager.default.fileExists(atPath: directory.path) { return true }
        return (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil
    }

    static func downscaled(_ image: UIImage) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let longest = max(pixelWidth, pixelHeight)
        guard longest > maxEdge else { return image }
        let ratio = maxEdge / longest
        let target = CGSize(width: (pixelWidth * ratio).rounded(), height: (pixelHeight * ratio).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
