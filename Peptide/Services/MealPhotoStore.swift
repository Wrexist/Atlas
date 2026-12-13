import UIKit

/// The photo a meal was scanned from, kept as a small square-ish JPEG next
/// to the app's data so the diary shows the plate the user actually ate
/// instead of a guess from its name. One file per diary entry, named by
/// its id. Stays on this device: the synced entry carries no image, so
/// another device falls back to the food's artwork.
///
/// `@unchecked Sendable`: `NSCache` and `FileManager` are thread-safe and
/// nothing here changes after `init`.
final class MealPhotoStore: @unchecked Sendable {
    static let shared = MealPhotoStore()

    /// A diary tile at the largest accessibility size, about 120 pt, @3x.
    static let maxPixelSize: CGFloat = 480

    private let directory: URL
    private let cache = NSCache<NSUUID, UIImage>()
    /// Entries already looked up with no photo, so a diary of described
    /// meals doesn't touch the disk on every render.
    private let misses = NSCache<NSUUID, NSNull>()

    init(directory: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.directory = directory ?? base.appendingPathComponent("MealPhotos", isDirectory: true)
        cache.countLimit = 120
    }

    /// Saves `photo` for each entry. Failing to write only costs the
    /// picture, so errors are logged, not thrown.
    func save(_ photo: UIImage, for ids: [UUID]) {
        let small = photo.resizedTo(maxEdge: Self.maxPixelSize) ?? photo
        guard !ids.isEmpty, let data = small.jpegData(compressionQuality: 0.8) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for id in ids {
                try data.write(to: url(for: id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                cache.setObject(small, forKey: id as NSUUID)
                misses.removeObject(forKey: id as NSUUID)
            }
        } catch {
            AppLog.diagnostics.error("Meal photo not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    func photo(for id: UUID) -> UIImage? {
        if let cached = cache.object(forKey: id as NSUUID) { return cached }
        guard misses.object(forKey: id as NSUUID) == nil else { return nil }
        guard let image = UIImage(contentsOfFile: url(for: id).path) else {
            misses.setObject(NSNull(), forKey: id as NSUUID)
            return nil
        }
        cache.setObject(image, forKey: id as NSUUID)
        return image
    }

    func remove(_ ids: [UUID]) {
        for id in ids {
            cache.removeObject(forKey: id as NSUUID)
            try? FileManager.default.removeItem(at: url(for: id))
        }
    }

    /// Deletes photos whose meal is gone. Run at launch rather than on
    /// delete, since Undo brings a deleted meal back under the same id.
    func prune(keeping ids: Set<UUID>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let gone = files.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
            .filter { !ids.contains($0) }
        remove(gone)
    }

    private func url(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("jpg")
    }
}
