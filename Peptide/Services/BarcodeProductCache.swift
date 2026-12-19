import Foundation

/// File-backed cache of resolved barcode products. Lives in the system
/// `Caches/` directory so the OS can evict it under storage pressure
/// without touching user data, and is kept off the CloudKit-backed
/// SwiftData container — these entries are infrastructure, not user
/// records, so they shouldn't burn iCloud quota or sync across devices.
///
/// One JSON file per barcode keeps the implementation trivial: no
/// schema migrations, no index, and a "clear" is a single directory
/// removal. The TTL is enforced on read by comparing file creation
/// dates (reset by every atomic write) rather than baking timestamps
/// into the payload. Modification dates carry recency instead: a write
/// sets it, and so does a read that marks the product as used.
actor BarcodeProductCache {

    static let shared = BarcodeProductCache()

    /// 30 days. Open Food Facts data changes slowly (a product's
    /// nutrition panel almost never moves), so a long TTL trades a
    /// negligible accuracy risk for a meaningful offline-experience win.
    static let defaultTTL: TimeInterval = 60 * 60 * 24 * 30

    /// Soft cap. The cache prunes the oldest entries on the next write
    /// once it crosses this threshold. Set generously — each entry is
    /// ~3 KB, so 500 entries is ~1.5 MB on disk.
    static let defaultMaxEntries: Int = 500

    private let directory: URL
    private let ttl: TimeInterval
    private let maxEntries: Int
    private let fileManager: FileManager

    init(
        directory: URL? = nil,
        ttl: TimeInterval = BarcodeProductCache.defaultTTL,
        maxEntries: Int = BarcodeProductCache.defaultMaxEntries,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        self.ttl = ttl
        self.maxEntries = maxEntries
        self.directory = directory ?? Self.defaultDirectory(using: fileManager)
        try? fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    /// Returns the cached product when present and within TTL, or read
    /// off its package by Atlas AI at any age. Treats any I/O or decoding
    /// error as a cache miss — the caller refetches.
    /// `markingUsed` moves a re-scanned product to the front of
    /// `recent` and the back of the eviction queue; background reads
    /// such as the Spotlight reindex leave recency alone.
    func read(barcode: String, markingUsed: Bool = false) -> ScannedProduct? {
        let url = fileURL(for: barcode)
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              let written = attrs[.creationDate] as? Date,
              let data = try? Data(contentsOf: url),
              let product = try? Self.decoder.decode(ScannedProduct.self, from: data).sanitizingWeights(),
              isLive(product, written: written, now: Date())
        else {
            return nil
        }
        if markingUsed {
            try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        }
        return product
    }

    /// Writes atomically so a partial write can't corrupt a later read.
    /// Best-effort: encoding/I/O failures are swallowed because a cache
    /// miss on the next call is the worst that can happen.
    /// Runs LRU eviction after writes to keep the cache from growing
    /// without bound.
    func write(_ product: ScannedProduct) {
        guard let data = try? Self.encoder.encode(product) else { return }
        try? data.write(to: fileURL(for: product.barcode), options: .atomic)
        pruneIfNeeded()
    }

    /// Returns the `limit` most-recently-scanned products, ordered by
    /// last-used-first. Used by the scanner UI to surface a "recently
    /// scanned" row above the live viewfinder so users can re-log
    /// without re-aiming the camera.
    ///
    /// Stops opening files once `limit` live entries are found.
    func recent(limit: Int) -> [ScannedProduct] {
        guard limit > 0 else { return [] }
        let now = Date()
        var out: [ScannedProduct] = []
        for entry in entriesByDescendingModifiedDate() {
            guard out.count < limit else { break }
            guard
                let data = try? Data(contentsOf: entry.url),
                let product = try? Self.decoder.decode(ScannedProduct.self, from: data).sanitizingWeights(),
                isLive(product, written: entry.written, now: now)
            else { continue }
            out.append(product)
        }
        return out
    }

    /// Within the TTL, or a paid Atlas AI package read: Open Food Facts
    /// has no record to refresh it from, so expiring it would turn the
    /// barcode back into "not found" and charge another read.
    private func isLive(_ product: ScannedProduct, written: Date, now: Date) -> Bool {
        product.readFromPackage == true || now.timeIntervalSince(written) <= ttl
    }

    /// Removes every cached entry. Used by tests and by a future
    /// "clear cache" affordance in settings.
    func clear() {
        try? fileManager.removeItem(at: directory)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: - Eviction

    /// LRU prune to `maxEntries`. Called from `write` so the cache
    /// self-trims as the user scans more products. Cheap when under cap.
    private func pruneIfNeeded() {
        let entries = entriesByDescendingModifiedDate()
        guard entries.count > maxEntries else { return }
        for entry in entries.dropFirst(maxEntries) {
            try? fileManager.removeItem(at: entry.url)
        }
    }

    private struct DirectoryEntry {
        let url: URL
        let written: Date
        let modified: Date
    }

    private func entriesByDescendingModifiedDate() -> [DirectoryEntry] {
        let contents = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        )) ?? []
        return contents
            .compactMap { url -> DirectoryEntry? in
                guard url.pathExtension == "json" else { return nil }
                let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                return DirectoryEntry(
                    url: url,
                    written: values?.creationDate ?? .distantPast,
                    modified: values?.contentModificationDate ?? .distantPast
                )
            }
            .sorted { $0.modified > $1.modified }
    }

    // MARK: - Internals

    /// Builds the on-disk URL for a cache entry. Barcodes from the OFF
    /// lookup path are normalised to 8-14 digits, and the OCR fallback
    /// builds `ocr:<uuid>` keys — both are safe filenames. A future
    /// caller might pass an unsafe key; rather than trap (a cache must
    /// never be able to crash the app), any character outside the
    /// filename-safe set is replaced with `_`. This both prevents a
    /// crash and keeps a malformed key (slashes, `..`) from escaping
    /// the sandbox-allowed Caches directory.
    private func fileURL(for barcode: String) -> URL {
        let sanitised = String(barcode.map { ch -> Character in
            (ch.isLetter || ch.isNumber || ch == ":" || ch == "-" || ch == "_") ? ch : "_"
        })
        let key = sanitised.isEmpty ? "_" : sanitised
        return directory.appendingPathComponent("\(key).json")
    }

    private static func defaultDirectory(using fileManager: FileManager) -> URL {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        // v2: entries written before `nutritionMissing` existed can't tell
        // a blank Open Food Facts record from real zeros, so they're left behind.
        return base.appendingPathComponent("PeptideBarcode-v2", isDirectory: true)
    }

    // Non-Sendable but thread-safe for read-only use after config.
    nonisolated(unsafe) private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    nonisolated(unsafe) private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
