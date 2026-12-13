import Foundation

/// The packages the person scanned for photographed foods, so the next
/// photo of the same food gets the same package's label values without
/// scanning again.
///
/// Kept in UserDefaults on this device only, like `ScanCorrectionMemory`:
/// it's scanner tuning, not part of the synced record.
@MainActor
final class PackageMemory {
    static let shared = PackageMemory()

    /// Enough distinct packages to cover a person's regular groceries.
    static let maxStored = 60

    struct Entry: Codable, Equatable, Sendable {
        /// Folded names the food goes by: the scanner's and the package's.
        var keys: [String]
        var product: ScannedProduct
        var date: Date
    }

    private static let storeKey = "com.peptidesai.app.package-memory.v1"
    private let defaults: UserDefaults

    /// Newest first.
    private(set) var entries: [Entry]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.storeKey)
            .flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// Remembers every logged food whose values came from a package.
    func remember(_ items: [EditableFoodItem], now: Date = Date()) {
        let fresh = items.compactMap { PackageMatchEngine.memoryEntry(for: $0, now: now) }
        guard !fresh.isEmpty else { return }
        entries = PackageMatchEngine.merged(fresh, into: entries, limit: Self.maxStored)
        defaults.set(try? JSONEncoder().encode(entries), forKey: Self.storeKey)
    }

    /// Belongs to whoever was signed in: cleared with the other device-only
    /// scan records on erase or account switch.
    func eraseAll() {
        entries = []
        defaults.removeObject(forKey: Self.storeKey)
    }

    /// Swaps in a remembered package for each food that goes by a name it
    /// was scanned under before.
    func applied(to items: [EditableFoodItem]) -> [EditableFoodItem] {
        PackageMatchEngine.applyingRemembered(entries, to: items)
    }
}
