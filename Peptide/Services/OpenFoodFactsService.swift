import Foundation

/// Looks up packaged-food barcodes against the Open Food Facts public
/// database and returns the result as a normalized `ScannedProduct`.
///
/// Open Food Facts is free and unauthenticated, but does require a
/// descriptive User-Agent — anonymous clients are rate-limited. Results
/// are written through `BarcodeProductCache` so repeat scans (and
/// offline reads) are instant.
///
/// Pattern matches `MealScannerService`: a `Sendable` final class with
/// a shared singleton, an injectable `URLSession` for tests, and an
/// error enum the UI maps to user-visible copy.
final class OpenFoodFactsService: Sendable {

    static let shared = OpenFoodFactsService()

    private let session: URLSession
    private let cache: BarcodeProductCache
    private let baseURL: URL
    private let userAgent: String

    /// Entries older than this trigger a background refresh on the next
    /// read while still returning the cached value immediately. OFF
    /// product entries are amended slowly by volunteer editors, so a
    /// weekly check is plenty to stay current without thrashing.
    static let staleAfter: TimeInterval = 60 * 60 * 24 * 7
    /// A cached product with no package weight is re-checked at most this
    /// often: many records have no quantity at all and never gain one.
    static let missingPackageRefreshAfter: TimeInterval = 60 * 60 * 24

    /// `fields=` trims the response from ~80 KB to ~3 KB by only asking
    /// for the keys we actually map. Listed once here so the wire shape
    /// and the decoder stay in sync.
    private static let requestedFields = [
        "product_name",
        "product_name_sv",
        "product_name_en",
        "generic_name",
        "generic_name_sv",
        "brands",
        "image_front_url",
        "image_front_small_url",
        "image_url",
        "serving_size",
        "serving_quantity",
        "product_quantity",
        "quantity",
        "nutriments",
        "nutriscore_grade",
        "nova_group",
        "categories_tags",
    ].joined(separator: ",")

    private static let defaultBaseURL = URL.staticHTTPS("https://world.openfoodfacts.org/api/v2/product/")
    private static let defaultSearchURL = URL.staticHTTPS("https://world.openfoodfacts.org/cgi/search.pl")

    /// OFF asks for "AppName/Version (contact)"; shared by every
    /// Open *Facts client so the version follows the build.
    static let defaultUserAgent: String = {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        return "Atlas/\(version) (https://peptidesai.com)"
    }()

    private let searchURL: URL

    /// OFF's documented ceiling for `/cgi/search.pl` is 10 requests per
    /// minute per IP. The food-library UI debounces at 500 ms and only
    /// fires once the user pauses, but a heavy typist can still squeeze
    /// past that, so the in-memory query cache below is the real
    /// safety net.
    static let searchMaxPageSize: Int = 25

    /// Minimum query length we'll hit OFF for. Shared with the UI
    /// layer so both sides agree on what counts as "too short to
    /// search".
    static let minimumSearchQueryLength: Int = 2

    /// In-memory search-cache TTL. 10 minutes absorbs a user typing
    /// the same word twice in one session without inflating memory,
    /// and short enough that re-opening the library after editing
    /// favorites sees fresh ranking.
    static let searchCacheTTL: TimeInterval = 10 * 60

    /// Hard cap on cached queries. ~64 × ~5 KB each ≈ 320 KB upper
    /// bound. Pathological tap-typing can't grow the cache past this.
    static let searchCacheMaxEntries: Int = 64

    /// Local sliding-window rate limit, one below OFF's documented
    /// 10/min ceiling for safety. Cache hits bypass the limiter.
    static let searchRateLimitMaxRequests: Int = 8
    static let searchRateLimitWindowSeconds: TimeInterval = 60

    init(
        session: URLSession = .shared,
        cache: BarcodeProductCache = .shared,
        baseURL: URL = OpenFoodFactsService.defaultBaseURL,
        searchURL: URL = OpenFoodFactsService.defaultSearchURL,
        userAgent: String = OpenFoodFactsService.defaultUserAgent
    ) {
        self.session = session
        self.cache = cache
        self.baseURL = baseURL
        self.searchURL = searchURL
        self.userAgent = userAgent
    }

    enum LookupError: Error, LocalizedError, Equatable {
        case invalidBarcode
        case notFound
        case rateLimited
        /// Local sliding-window throttle blocked the call before it
        /// hit the network. Distinct from `.rateLimited` (which is a
        /// 429 from OFF itself) so the UI can show "catch your breath"
        /// copy instead of "OFF is busy".
        case throttledLocally(secondsToRetry: Int)
        case networkUnavailable
        case requestFailed(status: Int)
        /// Retries against OFF's gateway have been exhausted on
        /// transient 5xx errors (502/503/504) or repeated transport
        /// failures. Surfaced as its own case so the error UI can
        /// nudge the user toward the photo fallback instead of just
        /// repeating "try again".
        case serviceUnavailable
        case decodeFailure

        // Wrapped in `String(localized:)` so each case's copy gets
        // picked up by Xcode's string-catalog extractor and matched
        // against `Localizable.xcstrings`. SwiftUI `Text(...)` would
        // auto-localize for us, but error messages get surfaced via
        // `errorDescription` (a plain `String?`), bypassing that path.
        var errorDescription: String? {
            switch self {
            case .invalidBarcode:
                String(localized: "That barcode doesn't look right. Try scanning again.")
            case .notFound:
                String(localized: "We couldn't find that product. Try a photo instead?")
            case .rateLimited:
                String(localized: "Open Food Facts is busy right now. Try again in a minute.")
            case .throttledLocally(let seconds):
                String(
                    localized: "Catch your breath — searching too fast. Try again in \(seconds)s.",
                    comment: "Local rate-limiter hit. Seconds is the time until the next slot opens."
                )
            case .networkUnavailable:
                String(localized: "You're offline, and this isn't saved on your phone yet. Reconnect, or photograph the label.")
            case .requestFailed:
                String(localized: "Couldn't look up that product. Please try again.")
            case .serviceUnavailable:
                String(localized: "Open Food Facts is briefly unavailable. Try again in a moment, or snap a photo of the label instead.")
            case .decodeFailure:
                String(localized: "We got an unexpected response from the food database.")
            }
        }
    }

    /// HTTP statuses we treat as transient OFF-gateway/availability
    /// failures and retry with backoff. 500 is excluded because it
    /// usually indicates a request-side problem (malformed query,
    /// missing field) where retrying won't change the outcome — the
    /// existing `.requestFailed` path lets the user surface that to
    /// support. 502/503/504 are the codes OFF emits when its edge or
    /// upstream is briefly overloaded; observed in the wild around
    /// peak hours and self-resolving within seconds. `-1` is the
    /// sentinel emitted by `performLookup` for URLSession transport
    /// errors (timeout, dropped connection) — those are at least as
    /// retryable as a 502.
    private static let retryableStatuses: Set<Int> = [-1, 502, 503, 504]

    /// Backoff schedule between retry attempts. Three attempts total
    /// (initial + two retries) with a worst-case added wait of ~1.2s,
    /// which keeps the perceived latency in "slow scan" territory
    /// rather than "stuck".
    private static let retryBackoffs: [Duration] = [
        .milliseconds(300),
        .milliseconds(900),
    ]

    /// Resolves a barcode to a `ScannedProduct`. Checks the cache first;
    /// on miss, hits the network and writes through. Stale-but-valid
    /// cache hits return immediately and trigger a fire-and-forget
    /// refetch in the background — the user sees instant data, and the
    /// next scan benefits from the updated entry. `Task.cancel()` on
    /// the caller propagates because `URLSession.data(for:)` is
    /// cancellation-aware.
    func fetch(barcode: String) async throws -> ScannedProduct {
        let normalized = try Self.normalize(barcode: barcode)

        // Entries cached before weights were bounded can hold values such
        // as 1e30; they are served without those weights.
        if let stored = await cache.read(barcode: normalized, markingUsed: true) {
            let cached = Self.sanitizingWeights(stored)
            // Entries cached before the printed `quantity` was read have
            // no package weight; refresh those too so the Package tab
            // shows up on a later scan — once a day, not on every scan.
            // Entries cached before names and drinks were read refresh
            // once too, so a Swedish name or the ml picker shows next scan.
            if Self.isStale(cached) || Self.needsPackageWeightRefresh(cached) || Self.predatesNameFields(cached) {
                // No [weak self] — the service is a long-lived shared
                // instance, so a strong capture for the refresh task
                // is correct and avoids silently dropping work if a
                // test ever decoupled the singleton lifecycle.
                Task.detached {
                    do {
                        try await self.refreshInBackground(barcode: normalized, cached: cached)
                    } catch {
                        // Background refresh failures used to disappear
                        // silently. Surface them to Console.app so a
                        // batch of stale entries doesn't go unnoticed —
                        // the user still gets the cached response on
                        // this call, so this is diagnostic-only.
                        AppLog.persistence.error(
                            "Barcode background refresh failed for \(normalized, privacy: .private): \(error.localizedDescription, privacy: .public)"
                        )
                    }
                }
            }
            return cached
        }

        let product = try await fetchFromNetwork(barcode: normalized)
        await cache.write(product)
        return product
    }

    /// Files a product read from its package under its real barcode, so
    /// a re-scan lands on it without another paid read and it shows in
    /// "Recently scanned". Synthetic `ai:`/`ocr:` codes are never filed.
    func remember(_ product: ScannedProduct) async {
        guard (try? Self.normalize(barcode: product.barcode)) == product.barcode else { return }
        await cache.write(product)
    }

    /// Returns the `limit` most-recently-scanned products, surfaced by
    /// the scanner UI as a one-tap re-log row. Pure cache read — never
    /// hits the network.
    func recent(limit: Int = 5) async -> [ScannedProduct] {
        await cache.recent(limit: limit).map(Self.sanitizingWeights)
    }

    /// Free-text search against Open Food Facts. Returns the top
    /// `pageSize` products (capped at `searchMaxPageSize`) matching the
    /// query, normalised to the same `ScannedProduct` shape barcode
    /// lookups produce.
    ///
    /// `/cgi/search.pl` is the only OFF endpoint that supports
    /// full-text product-name search today — v2 search is barcode/
    /// taxonomy-only and `search-a-licious` is still beta. The endpoint
    /// is rate-limited to 10 req/min/IP, so callers should debounce
    /// keystrokes (the food library uses 500 ms) and rely on the
    /// in-memory query cache for repeats.
    ///
    /// Throws `LookupError.notFound` on empty results so the caller can
    /// branch the empty state the same way it does for a missed barcode.
    ///
    /// `leavingFree` keeps that many rate-limit slots for someone else:
    /// background callers pass it so they never spend the budget a
    /// user's next typed search needs.
    func search(query: String, pageSize: Int = 20, leavingFree: Int = 0) async throws -> [ScannedProduct] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= Self.minimumSearchQueryLength else { return [] }

        if let hit = await Self.searchCache.read(query: trimmed) {
            return hit
        }

        // Local sliding-window throttle. Cache hits already returned
        // above, so we only spend budget on calls that would actually
        // round-trip. A 429 from OFF itself still maps to
        // `.rateLimited` further down — these are distinct failure
        // modes so the UI copy can differ.
        let requestedAt = Date()
        switch await Self.searchRateLimiter.requestSlot(now: requestedAt, leavingFree: leavingFree) {
        case .allowed:
            break
        case .denied(let secondsToRetry):
            throw LookupError.throttledLocally(secondsToRetry: secondsToRetry)
        }

        let cappedPageSize = max(1, min(pageSize, Self.searchMaxPageSize))
        var components = URLComponents(url: searchURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "search_terms", value: trimmed),
            URLQueryItem(name: "search_simple", value: "1"),
            URLQueryItem(name: "action", value: "process"),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: String(cappedPageSize)),
            URLQueryItem(name: "fields", value: Self.searchRequestedFields),
            URLQueryItem(name: "sort_by", value: "unique_scans_n"),
        ]
        // Search has no barcode, so `.invalidBarcode` would be a
        // misleading user-visible message. `.requestFailed` reads as
        // "something went wrong on our side, try again" — the right
        // shape for a URL-assembly failure on a text search.
        guard let url = components?.url else { throw LookupError.requestFailed(status: -1) }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        // Same retry policy as the barcode path: transient OFF gateway
        // errors (502/503/504) and URLSession transport hiccups (-1)
        // self-resolve within a second or two; let the loop absorb them
        // rather than surfacing as a hard failure on the first attempt.
        let maxAttempts = Self.retryBackoffs.count + 1
        var finalData: Data?
        var finalResponse: HTTPURLResponse?
        attempts: for attempt in 0..<maxAttempts {
            if attempt > 0 {
                try await Task.sleep(for: Self.retryBackoffs[attempt - 1])
            }
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch let urlError as URLError where Self.isNetworkUnavailable(urlError) {
                throw LookupError.networkUnavailable
            } catch {
                if attempt == maxAttempts - 1 { throw LookupError.serviceUnavailable }
                continue
            }
            guard let http = response as? HTTPURLResponse else {
                if attempt == maxAttempts - 1 { throw LookupError.serviceUnavailable }
                continue
            }
            if Self.retryableStatuses.contains(http.statusCode) {
                if attempt == maxAttempts - 1 {
                    AppLog.persistence.error(
                        "OFF search \(http.statusCode, privacy: .public): retries exhausted"
                    )
                    throw LookupError.serviceUnavailable
                }
                continue
            }
            // Terminal status — exit and let the switch below classify.
            finalData = data
            finalResponse = http
            break attempts
        }
        guard let data = finalData, let http = finalResponse else {
            throw LookupError.serviceUnavailable
        }
        switch http.statusCode {
        case 200..<300:
            break
        case 429:
            // Telemetry: surface 429s to Console.app so we can spot
            // abuse patterns. Query is logged at `.private` so a
            // user's search terms don't leak into the device-wide
            // unified log.
            AppLog.persistence.error(
                "OFF rate-limited (429) for query: \(trimmed, privacy: .private)"
            )
            throw LookupError.rateLimited
        default:
            throw LookupError.requestFailed(status: http.statusCode)
        }

        let envelope: SearchEnvelope
        do {
            envelope = try Self.decoder.decode(SearchEnvelope.self, from: data)
        } catch {
            throw LookupError.decodeFailure
        }

        let fetchedAt = Date()
        let products: [ScannedProduct] = envelope.products.compactMap { raw in
            guard let id = raw.code?.trimmingCharacters(in: .whitespaces).nilIfEmpty
                    ?? raw.id?.trimmingCharacters(in: .whitespaces).nilIfEmpty
            else { return nil }
            return raw.toScannedProduct(barcode: id, fetchedAt: fetchedAt)
        }

        await Self.searchCache.write(query: trimmed, results: products)
        return products
    }

    /// Trims the search response from ~80 KB to ~5 KB for a typical
    /// 20-result page. Identical to the product-lookup field list with
    /// `code` and `id` added so the mapper can resolve a stable
    /// identifier for results that lack a scannable barcode.
    private static let searchRequestedFields = ([
        "code",
        "_id",
    ] + requestedFields.split(separator: ",").map(String.init))
        .joined(separator: ",")

    /// Process-lifetime query cache. Settings live as named constants
    /// at the top of the type so a future tweak only requires
    /// touching one place.
    private static let searchCache = SearchQueryCache(
        ttl: searchCacheTTL,
        maxEntries: searchCacheMaxEntries
    )

    /// Sliding-window throttle in front of `cgi/search.pl`. Consulted
    /// *after* the cache hit check so cached repeats never spend
    /// budget. See the top-of-type constants for the rationale on
    /// the chosen window.
    static let searchRateLimiter = OFFRateLimiter(
        maxRequests: searchRateLimitMaxRequests,
        windowSeconds: searchRateLimitWindowSeconds
    )

    static func isStale(_ product: ScannedProduct) -> Bool {
        Date().timeIntervalSince(product.fetchedAt) > staleAfter
    }

    /// An Open Food Facts entry cached before `nameMissing` existed. A
    /// package read by Atlas AI has no database record to refetch.
    static func predatesNameFields(_ product: ScannedProduct) -> Bool {
        product.nameMissing == nil && product.readFromPackage != true
    }

    static func needsPackageWeightRefresh(_ product: ScannedProduct) -> Bool {
        product.packageGrams == nil && Date().timeIntervalSince(product.fetchedAt) > missingPackageRefreshAfter
    }

    /// The product with any absurd serving or package weight dropped.
    static func sanitizingWeights(_ product: ScannedProduct) -> ScannedProduct {
        guard product.servingGrams?.plausiblePackGramsOrNil == nil && product.servingGrams != nil
                || product.packageGrams?.plausiblePackGramsOrNil == nil && product.packageGrams != nil
        else { return product }
        return ScannedProduct(
            barcode: product.barcode, name: product.name, brand: product.brand, imageURL: product.imageURL,
            servingSizeText: product.servingSizeText,
            servingGrams: product.servingGrams?.plausiblePackGramsOrNil,
            packageGrams: product.packageGrams?.plausiblePackGramsOrNil,
            per100g: product.per100g, nutriScore: product.nutriScore, novaGroup: product.novaGroup,
            fetchedAt: product.fetchedAt, nutritionMissing: product.nutritionMissing,
            readFromPackage: product.readFromPackage, isDrink: product.isDrink,
            nameMissing: product.nameMissing, categories: product.categories
        )
    }

    /// Net weight in grams from OFF's free-text `quantity`: "130 g",
    /// "0,5 kg", "33 cl", "6 x 33 cl". Liquids count a millilitre as a
    /// gram, close enough for drinks.
    static func packageGrams(fromQuantity text: String) -> Double? {
        guard let pattern = try? NSRegularExpression(
            pattern: #"(?:(\d+)\s*[x×*]\s*)?(\d+(?:[.,]\d+)?)\s*(mg|kg|gr|g|ml|cl|dl|l)\b"#,
            options: [.caseInsensitive]
        ), let match = pattern.firstMatch(
            in: text, range: NSRange(text.startIndex..., in: text)
        ) else { return nil }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        let count = group(1).flatMap(Double.init) ?? 1
        guard let amount = group(2).flatMap({ Double($0.replacingOccurrences(of: ",", with: ".")) }),
              let unit = group(3)?.lowercased(),
              let gramsPerUnit = gramsPerUnit[unit] else { return nil }
        return (count * amount * gramsPerUnit).plausiblePackGramsOrNil
    }

    /// The first non-blank name, or nil when the record has none.
    static func bestName(among names: [String?]) -> String? {
        names.lazy.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }.first
    }

    /// A drink by Open Food Facts' own taxonomy. Records without
    /// categories fall back to a liquid net quantity ("33 cl"), skipping
    /// oils and sauces that are also sold by volume but are calorie-dense.
    static func isDrink(categories: [String], quantity: String?, caloriesPer100: Double?) -> Bool {
        if !categories.isEmpty {
            return categories.contains { drinkCategories.contains($0) }
        }
        guard let quantity, isLiquidQuantity(quantity) else { return false }
        return (caloriesPer100 ?? 0) < 80
    }

    private static let drinkCategories: Set<String> = [
        "en:beverages", "en:waters", "en:carbonated-drinks", "en:sodas",
        "en:juices-and-nectars", "en:plant-based-beverages", "en:coffee-drinks",
        "en:tea-based-beverages", "en:energy-drinks", "en:milks",
    ]

    /// "33 cl", "1,5 l", "6 x 50 cl" — a printed volume, not a weight.
    static func isLiquidQuantity(_ text: String) -> Bool {
        text.range(of: #"\d\s*(ml|cl|dl|l|liter|litre)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let gramsPerUnit: [String: Double] = [
        "mg": 0.001, "g": 1, "gr": 1, "kg": 1000,
        "ml": 1, "cl": 10, "dl": 100, "l": 1000,
    ]

    private func refreshInBackground(barcode: String, cached: ScannedProduct) async throws {
        let fresh = try await fetchFromNetwork(barcode: barcode)
        await cache.write(Self.refreshed(fresh, over: cached))
    }

    /// The record a background refresh files: the fresh one, keeping a
    /// name Atlas AI gave the cached copy while the database still has
    /// none, or "Recently scanned" flips back to "Unknown product".
    static func refreshed(_ fresh: ScannedProduct, over cached: ScannedProduct) -> ScannedProduct {
        SmartFoodLogic.record(fresh, namedAs: cached) ?? fresh
    }

    // MARK: - Internals

    private func fetchFromNetwork(barcode: String) async throws -> ScannedProduct {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("\(barcode).json"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "fields", value: Self.requestedFields)]
        guard let url = components?.url else { throw LookupError.invalidBarcode }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        // Retry transient OFF-gateway errors (502/503/504) before
        // surfacing failure. Anything non-retryable (404, 429, decode,
        // genuine offline) propagates on the first attempt.
        let maxAttempts = Self.retryBackoffs.count + 1
        for attempt in 0..<maxAttempts {
            if attempt > 0 {
                try await Task.sleep(for: Self.retryBackoffs[attempt - 1])
            }
            do {
                return try await performLookup(request: request, barcode: barcode)
            } catch let error as LookupError {
                if case .requestFailed(let status) = error,
                   Self.retryableStatuses.contains(status) {
                    if attempt == maxAttempts - 1 {
                        AppLog.persistence.error(
                            "OFF \(status, privacy: .public) for \(barcode, privacy: .private): retries exhausted"
                        )
                        throw LookupError.serviceUnavailable
                    }
                    continue
                }
                throw error
            }
        }
        // Compiler can't see that the loop always returns or throws.
        throw LookupError.serviceUnavailable
    }

    /// Single round-trip against OFF. Extracted so the retry loop in
    /// `fetchFromNetwork(barcode:)` can call it once per attempt
    /// without duplicating decode / status-mapping logic.
    private func performLookup(request: URLRequest, barcode: String) async throws -> ScannedProduct {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError where Self.isNetworkUnavailable(urlError) {
            // Genuinely offline. The error card hints that cached
            // results still work, so the user knows what to expect.
            throw LookupError.networkUnavailable
        } catch {
            // Timeouts and other transport errors are re-triable — the
            // server is probably reachable, just slow or transiently
            // unhappy. requestFailed exposes the "Try again" path.
            throw LookupError.requestFailed(status: -1)
        }

        guard let http = response as? HTTPURLResponse else {
            throw LookupError.requestFailed(status: -1)
        }
        switch http.statusCode {
        case 200..<300:                  break
        case 404:                        throw LookupError.notFound
        case 429:                        throw LookupError.rateLimited
        default:
            AppLog.persistence.error("OFF lookup returned status \(http.statusCode, privacy: .public)")
            throw LookupError.requestFailed(status: http.statusCode)
        }

        let envelope: APIEnvelope
        do {
            envelope = try Self.decoder.decode(APIEnvelope.self, from: data)
        } catch {
            throw LookupError.decodeFailure
        }

        guard envelope.status == 1, let raw = envelope.product else {
            throw LookupError.notFound
        }

        return raw.toScannedProduct(barcode: barcode, fetchedAt: Date())
    }

    /// Open Food Facts accepts EAN-13, EAN-8, UPC-A, UPC-E and ITF-14
    /// codes — all numeric, all between 8 and 14 characters. Whitespace
    /// is stripped because barcode SDKs sometimes pad short codes.
    static func normalize(barcode: String) throws -> String {
        let trimmed = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...14).contains(trimmed.count),
              trimmed.allSatisfy(\.isASCII),
              trimmed.allSatisfy(\.isNumber)
        else {
            throw LookupError.invalidBarcode
        }
        return trimmed
    }

    /// Shared decoder for the OFF response shapes. No date strategy
    /// configured because OFF's product payloads carry no dates we
    /// decode — `fetchedAt` is stamped client-side. Kept as a single
    /// instance so we don't pay the (small) allocation cost on every
    /// request.
    private static let decoder = JSONDecoder()

    /// Allow-listed host suffixes for product image URLs. OFF data is
    /// community-edited, so the `image_front_*` fields are
    /// effectively user-controlled — accepting arbitrary HTTPS hosts
    /// would let a malicious record exfiltrate the user's IP and scan
    /// signal to any third-party server the moment AsyncImage starts
    /// loading. Scope to OFF's own image CDNs.
    private static let trustedImageHostSuffixes: [String] = [
        ".openfoodfacts.org",
        ".openfoodfacts.net",
    ]

    /// Validates a community-supplied image URL string before letting
    /// AsyncImage load it. Drops anything that isn't HTTPS, lacks a
    /// host, or whose host doesn't end in one of
    /// `trustedImageHostSuffixes`. Visible-for-tests via `static`.
    static func safeImageURL(from raw: String) -> URL? {
        guard let url = URL(string: raw),
              url.scheme == "https",
              let host = url.host?.lowercased()
        else { return nil }
        // Exact-host match against the trust list (e.g. "openfoodfacts.org")
        // or a sub-domain (".openfoodfacts.org" suffix).
        for suffix in trustedImageHostSuffixes {
            let bareHost = String(suffix.dropFirst())
            if host == bareHost || host.hasSuffix(suffix) {
                return url
            }
        }
        return nil
    }

    /// Only a device with no connection is "offline". A timeout or a
    /// dropped connection means OFF is slow, so those go through the
    /// retry loop and end as `.serviceUnavailable`.
    private static func isNetworkUnavailable(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
            return true
        default:
            return false
        }
    }
}

// MARK: - Wire types

private extension OpenFoodFactsService {

    /// Top-level Open Food Facts response. `status` is 1 on hit, 0 on
    /// miss; we treat a 200 with `status == 0` as a 404 so the caller
    /// only branches once.
    struct APIEnvelope: Decodable {
        let status: Int
        let product: RawProduct?
    }

    /// Mirror of the OFF product subset we requested via `fields=`.
    /// Most nutrient keys contain hyphens, so the field names use
    /// `CodingKeys` to map. Every numeric is `Double?` because OFF
    /// occasionally serializes them as strings or omits them entirely
    /// for incomplete records.
    struct RawProduct: Decodable {
        /// Search-only — the barcode the product is indexed under.
        /// Absent on barcode-lookup responses where it's redundant.
        let code: String?
        /// Search-only fallback identifier for products without a
        /// scannable barcode. Decoded from OFF's `_id` field.
        let id: String?
        let productName: String?
        /// Language-specific names. Swedish records often carry only
        /// `product_name_sv`, which left `product_name` empty and the
        /// review titled "Unknown product".
        let productNameSV: String?
        let productNameEN: String?
        let genericName: String?
        let genericNameSV: String?
        let brands: String?
        /// The 400 px front packshot, sharp enough to cut the product
        /// out of; the 200 px one is the fallback for older records.
        let imageFrontURL: String?
        let imageFrontSmallURL: String?
        /// The product's main photo, set on some records that never had
        /// a front picture chosen for their language.
        let imageURL: String?
        let servingSize: String?
        let servingQuantity: FlexibleDouble?
        let productQuantity: FlexibleDouble?
        /// The printed net weight, e.g. "130 g" or "6 x 33 cl". Many
        /// entries carry only this and no `product_quantity`.
        let quantity: String?
        let nutriments: RawNutriments?
        let nutriscoreGrade: String?
        let novaGroup: FlexibleInt?
        /// Taxonomy tags such as "en:beverages", used to tell a drink
        /// from a food.
        let categoriesTags: [String]?

        enum CodingKeys: String, CodingKey {
            case code               = "code"
            case id                 = "_id"
            case productName        = "product_name"
            case productNameSV      = "product_name_sv"
            case productNameEN      = "product_name_en"
            case genericName        = "generic_name"
            case genericNameSV      = "generic_name_sv"
            case brands             = "brands"
            case imageFrontURL      = "image_front_url"
            case imageFrontSmallURL = "image_front_small_url"
            case imageURL           = "image_url"
            case servingSize        = "serving_size"
            case servingQuantity    = "serving_quantity"
            case productQuantity    = "product_quantity"
            case quantity           = "quantity"
            case nutriments         = "nutriments"
            case nutriscoreGrade    = "nutriscore_grade"
            case novaGroup          = "nova_group"
            case categoriesTags     = "categories_tags"
        }

        /// Names in the order the user reads best: their own language's
        /// product name, the main one, English, then the generic names.
        var localizedNames: [String?] {
            let swedishFirst = Locale.current.language.languageCode?.identifier == "sv"
            let product = swedishFirst ? [productNameSV, productName, productNameEN]
                : [productName, productNameEN, productNameSV]
            let generic = swedishFirst ? [genericNameSV, genericName] : [genericName, genericNameSV]
            return product + generic
        }

        func toScannedProduct(barcode: String, fetchedAt: Date) -> ScannedProduct {
            let productTitle = OpenFoodFactsService.bestName(among: localizedNames)
            let resolvedName = productTitle
                ?? brands?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? String(localized: "Unknown product")

            let n = nutriments
            // Prefer `energy-kcal_100g`. OFF normalises `energy_100g` to
            // kJ whatever unit the contributor typed (`energy_unit`
            // describes their entry, not this field), so it always
            // converts. A kcal field past what pure fat carries
            // (900 per 100 g) is usually kJ typed into it, so it falls
            // back to the kJ field.
            var calories = n?.energyKcal100g.plausible(within: 0...900)
                ?? n?.energy100g.plausible(within: 0...3_800)
                    .map { $0 / 4.184 }
                    .flatMap { (0...900).contains($0) ? $0 : nil }
            let rawMacros = [n?.proteins100g, n?.carbohydrates100g, n?.fat100g]
            var protein = n?.proteins100g.plausible(within: 0...100)
            var carbs = n?.carbohydrates100g.plausible(within: 0...100)
            var fat = n?.fat100g.plausible(within: 0...100)
            // A stated macro outside 0–100 g is a typo, and logging it as
            // 0 g would be a silent zero. 100 g of food also can't hold
            // much more than 100 g of macros. Either way the record has
            // no nutrition worth logging, so the user is sent to Edit.
            let statedMacroRejected = rawMacros.contains { $0?.value != nil && $0.plausible(within: 0...100) == nil }
            if statedMacroRejected || (protein ?? 0) + (carbs ?? 0) + (fat ?? 0) > 105 {
                (calories, protein, carbs, fat) = (nil, nil, nil, nil)
            }

            let per100 = ScannedProduct.Nutriments(
                calories: calories ?? 0,
                proteinG: protein ?? 0,
                carbsG:   carbs ?? 0,
                fatG:     fat ?? 0,
                fiberG:   n?.fiber100g.plausible(within: 0...100),
                sugarsG:  n?.sugars100g.plausible(within: 0...100),
                micros:   n?.micronutrients(servingGrams: servingQuantity?.value?.positiveOrNil)
            )

            return ScannedProduct(
                barcode: barcode,
                name: resolvedName,
                brand: brands?.trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty,
                imageURL: imageFrontURL.flatMap(OpenFoodFactsService.safeImageURL(from:))
                    ?? imageFrontSmallURL.flatMap(OpenFoodFactsService.safeImageURL(from:))
                    ?? imageURL.flatMap(OpenFoodFactsService.safeImageURL(from:)),
                servingSizeText: servingSize?.trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty,
                // OFF occasionally serializes 0 for unknown weights —
                // collapse to nil so `defaultPortion` correctly skips
                // the .servings branch and the "Add" button stays live.
                servingGrams: servingQuantity?.value?.plausiblePackGramsOrNil,
                packageGrams: productQuantity?.value?.plausiblePackGramsOrNil
                    ?? quantity.flatMap(OpenFoodFactsService.packageGrams(fromQuantity:)),
                per100g: per100,
                nutriScore: nutriscoreGrade?.trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty,
                novaGroup: novaGroup?.value,
                fetchedAt: fetchedAt,
                nutritionMissing: [calories, protein, carbs, fat].allSatisfy { $0 == nil },
                isDrink: OpenFoodFactsService.isDrink(
                    categories: categoriesTags ?? [], quantity: quantity, caloriesPer100: calories
                ),
                nameMissing: productTitle == nil,
                categories: categoriesTags
            )
        }
    }

    /// Search-endpoint response. `products` is the only field we need —
    /// `count`, `page`, etc. are dropped on decode. Each entry uses the
    /// same `RawProduct` shape as the product-lookup endpoint, with
    /// `code` and `_id` added so we can pick a stable identifier even
    /// when the result has no barcode.
    struct SearchEnvelope: Decodable {
        let products: [RawProduct]
    }

    struct RawNutriments: Decodable {
        let energyKcal100g: FlexibleDouble?
        let energy100g: FlexibleDouble?
        let proteins100g: FlexibleDouble?
        let carbohydrates100g: FlexibleDouble?
        let fat100g: FlexibleDouble?
        let fiber100g: FlexibleDouble?
        let sugars100g: FlexibleDouble?
        let sodium100g: FlexibleDouble?
        let sodiumServing: FlexibleDouble?
        let salt100g: FlexibleDouble?
        let saltServing: FlexibleDouble?
        let potassium100g: FlexibleDouble?
        let potassiumServing: FlexibleDouble?
        let iron100g: FlexibleDouble?
        let ironServing: FlexibleDouble?
        let calcium100g: FlexibleDouble?
        let calciumServing: FlexibleDouble?
        let vitaminD100g: FlexibleDouble?
        let vitaminDServing: FlexibleDouble?
        let vitaminB12100g: FlexibleDouble?
        let vitaminB12Serving: FlexibleDouble?
        let saturatedFat100g: FlexibleDouble?
        let saturatedFatServing: FlexibleDouble?
        let monounsaturatedFat100g: FlexibleDouble?
        let monounsaturatedFatServing: FlexibleDouble?
        let polyunsaturatedFat100g: FlexibleDouble?
        let polyunsaturatedFatServing: FlexibleDouble?
        let cholesterol100g: FlexibleDouble?
        let cholesterolServing: FlexibleDouble?

        enum CodingKeys: String, CodingKey {
            case energyKcal100g     = "energy-kcal_100g"
            case energy100g         = "energy_100g"
            case proteins100g       = "proteins_100g"
            case carbohydrates100g  = "carbohydrates_100g"
            case fat100g            = "fat_100g"
            case fiber100g          = "fiber_100g"
            case sugars100g         = "sugars_100g"
            case sodium100g         = "sodium_100g"
            case sodiumServing      = "sodium_serving"
            case salt100g           = "salt_100g"
            case saltServing        = "salt_serving"
            case potassium100g      = "potassium_100g"
            case potassiumServing   = "potassium_serving"
            case iron100g           = "iron_100g"
            case ironServing        = "iron_serving"
            case calcium100g        = "calcium_100g"
            case calciumServing     = "calcium_serving"
            case vitaminD100g       = "vitamin-d_100g"
            case vitaminDServing    = "vitamin-d_serving"
            case vitaminB12100g     = "vitamin-b12_100g"
            case vitaminB12Serving  = "vitamin-b12_serving"
            case saturatedFat100g   = "saturated-fat_100g"
            case saturatedFatServing = "saturated-fat_serving"
            case monounsaturatedFat100g = "monounsaturated-fat_100g"
            case monounsaturatedFatServing = "monounsaturated-fat_serving"
            case polyunsaturatedFat100g = "polyunsaturated-fat_100g"
            case polyunsaturatedFatServing = "polyunsaturated-fat_serving"
            case cholesterol100g    = "cholesterol_100g"
            case cholesterolServing = "cholesterol_serving"
        }

        /// OFF normalises every mineral and vitamin to grams, per 100 g
        /// and per serving. The per-100 g value wins; a per-serving one
        /// is rescaled when the serving weight is known. Sodium falls
        /// back to salt, which labels state far more often (salt = 2.5 ×
        /// sodium). Unsaturated fat is only known when both the mono- and
        /// polyunsaturated parts are; one alone would understate it.
        func micronutrients(servingGrams: Double?) -> Micronutrients? {
            func grams(_ per100g: FlexibleDouble?, _ perServing: FlexibleDouble?) -> Double? {
                if let value = per100g?.value.flatMap(Self.plausibleGrams) { return value }
                guard let servingGrams, let value = perServing?.value else { return nil }
                return Self.plausibleGrams(value / servingGrams * 100)
            }
            let sodium = grams(sodium100g, sodiumServing)
                ?? grams(salt100g, saltServing).map { $0 / 2.5 }
            let unsaturated = grams(monounsaturatedFat100g, monounsaturatedFatServing)
                .flatMap { mono in grams(polyunsaturatedFat100g, polyunsaturatedFatServing).map { mono + $0 } }
            return Micronutrients(
                sodiumMg: sodium.map { $0 * 1_000 },
                potassiumMg: grams(potassium100g, potassiumServing).map { $0 * 1_000 },
                ironMg: grams(iron100g, ironServing).map { $0 * 1_000 },
                calciumMg: grams(calcium100g, calciumServing).map { $0 * 1_000 },
                vitaminDUg: grams(vitaminD100g, vitaminDServing).map { $0 * 1_000_000 },
                vitaminB12Ug: grams(vitaminB12100g, vitaminB12Serving).map { $0 * 1_000_000 },
                saturatedFatG: grams(saturatedFat100g, saturatedFatServing),
                unsaturatedFatG: unsaturated.flatMap(Self.plausibleGrams),
                cholesterolMg: grams(cholesterol100g, cholesterolServing).map { $0 * 1_000 }
            ).nonEmpty
        }

        /// No vitamin or mineral outweighs the 100 g it is part of; a
        /// crowd entry typed in mg into a gram field lands above that.
        private static func plausibleGrams(_ value: Double) -> Double? {
            value.isFinite && (0...100).contains(value) ? value : nil
        }
    }
}

/// Open Food Facts inconsistently serializes numeric fields as numbers
/// or as strings ("330", "1,5", "", "n/a"). These wrappers absorb the
/// variance: anything unreadable decodes to a nil `value` instead of
/// throwing, so one bad field can't fail the whole product or a whole
/// search page.
private struct FlexibleDouble: Decodable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) {
            value = d
        } else if let s = try? c.decode(String.self) {
            // `Double("nan")` and `Double("inf")` parse; neither is a nutrient.
            value = Double(s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
                .flatMap { $0.isFinite ? $0 : nil }
        } else {
            value = nil
        }
    }
}

private struct FlexibleInt: Decodable {
    let value: Int?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) {
            value = i
        } else if let d = try? c.decode(Double.self) {
            value = d.isFinite ? Int(exactly: d.rounded(.towardZero)) : nil
        } else if let s = try? c.decode(String.self) {
            value = Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            value = nil
        }
    }
}

private extension Optional where Wrapped == FlexibleDouble {
    /// The per-100 g value when OFF states one inside `range`.
    /// Crowd-sourced records can carry "nan", "inf", "1e30" or a value
    /// typed into the wrong field, so anything non-finite or outside
    /// what 100 g of food can physically hold counts as absent.
    func plausible(within range: ClosedRange<Double>) -> Double? {
        guard let value = self?.value, value.isFinite, range.contains(value) else { return nil }
        return value
    }
}

private extension Double {
    /// Returns the value if it is finite and strictly positive, else nil.
    /// Used to filter sentinel zeros and NaNs that OFF sometimes emits
    /// for unknown weights and energies.
    var positiveOrNil: Double? {
        (isFinite && self > 0) ? self : nil
    }

    /// Like `positiveOrNil`, but also drops absurd weights. OFF is
    /// crowd-sourced and carries values such as 1e30 in weight fields.
    var plausiblePackGramsOrNil: Double? {
        (isFinite && self > 0 && self <= 100_000) ? self : nil
    }
}

/// In-memory LRU cache for `search(query:)` results. Keyed by the
/// trimmed, lower-cased query so case-only repeats don't re-fetch. The
/// 10-minute TTL is short enough that a user re-opening the food
/// library after editing a custom food won't see stale rankings, and
/// long enough to coalesce keystroke-driven repeats inside a single
/// search session.
///
/// Bounded by `maxEntries` so a pathological typist (or a test harness
/// hammering the service) can't grow the cache without limit. Eviction
/// is by least-recently-written — search results don't track a last-
/// read timestamp because the read pattern is "consult once then
/// render".
actor SearchQueryCache {
    private struct CacheEntry {
        let results: [ScannedProduct]
        let writtenAt: Date
    }

    private let ttl: TimeInterval
    private let maxEntries: Int
    private var entries: [String: CacheEntry] = [:]
    private var insertionOrder: [String] = []

    init(ttl: TimeInterval, maxEntries: Int) {
        self.ttl = ttl
        self.maxEntries = max(1, maxEntries)
    }

    func read(query: String) -> [ScannedProduct]? {
        let key = Self.normalize(query)
        guard let entry = entries[key] else { return nil }
        if Date().timeIntervalSince(entry.writtenAt) > ttl {
            // Drop from both stores in lockstep — leaving the key in
            // `insertionOrder` would let a subsequent `write` produce
            // a duplicate entry there (the `entries[key] == nil` check
            // would pass and the key would be appended again).
            entries.removeValue(forKey: key)
            insertionOrder.removeAll { $0 == key }
            return nil
        }
        return entry.results
    }

    func write(query: String, results: [ScannedProduct]) {
        let key = Self.normalize(query)
        if entries[key] == nil {
            insertionOrder.append(key)
        }
        entries[key] = CacheEntry(results: results, writtenAt: Date())
        while insertionOrder.count > maxEntries {
            let oldest = insertionOrder.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }

    private static func normalize(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Sliding-window rate limiter. Keeps the timestamps of every call
/// that passed in the last `windowSeconds`; a request is allowed when
/// fewer than `maxRequests` of those are still in-window. Sliding (not
/// fixed) so a burst right before the window boundary doesn't get a
/// "free" second burst the moment the boundary crosses — protects the
/// downstream API from the worst pathological pattern.
///
/// The limiter pre-commits the slot on `.allowed` so two concurrent
/// callers can't both pass when only one slot remains. `.denied`
/// returns the wall-clock seconds until the oldest in-window
/// timestamp expires — the UI surfaces that as "try again in Ns".
actor OFFRateLimiter {

    enum Verdict: Equatable, Sendable {
        case allowed
        case denied(secondsToRetry: Int)
    }

    private let maxRequests: Int
    private let windowSeconds: TimeInterval
    private var timestamps: [Date] = []

    init(maxRequests: Int, windowSeconds: TimeInterval) {
        self.maxRequests = max(1, maxRequests)
        self.windowSeconds = max(0.001, windowSeconds)
    }

    /// `leavingFree` denies the request unless that many slots would
    /// still be open after it.
    func requestSlot(now: Date = Date(), leavingFree: Int = 0) -> Verdict {
        // Prune anything outside the sliding window first so the
        // count below is the live in-window total.
        let cutoff = now.addingTimeInterval(-windowSeconds)
        while let first = timestamps.first, first < cutoff {
            timestamps.removeFirst()
        }
        if timestamps.count < maxRequests - leavingFree {
            timestamps.append(now)
            return .allowed
        }
        // Caller has to wait until the oldest in-window timestamp
        // ages out. Ceil so the UI shows "try again in 1s" rather
        // than "0s" right at the edge.
        let oldest = timestamps.first ?? now
        let secondsToRetry = max(1, Int(
            (oldest.addingTimeInterval(windowSeconds).timeIntervalSince(now))
                .rounded(.up)
        ))
        return .denied(secondsToRetry: secondsToRetry)
    }

    /// Test-only: wipe state. Lets unit tests start each case with a
    /// clean window without standing up a fresh instance every time.
    func reset() {
        timestamps.removeAll()
    }
}
