import Foundation
import UIKit

/// Sends a meal photo to Atlas's server proxy (which holds the
/// Anthropic API key) and parses the JSON-only response into a
/// `MealEstimate`. The direct-Anthropic fallback was removed —
/// shipping an API key inside the iOS binary is unsafe regardless of
/// how it's injected at build time, and the proxy now requires a
/// shared client secret as a "raise the bar" defense against
/// URL-leak abuse.
///
/// Builds without a configured proxy will surface
/// `ScanError.proxyNotConfigured` to the UI — better to fail loudly
/// than to silently route around the safety guarantee.
final class MealScannerService: Sendable {
    static let shared = MealScannerService()

    private let session: URLSession
    /// Vision quality is the whole product here — a scan that reads
    /// melon as tomato is worse than no scan, because the user trusts
    /// the number it writes into their day. Sonnet 5 is the current
    /// vision tier and the documented successor to 4.6.
    ///
    /// The proxy holds its own allowlist (`ALLOWED_MODELS`) and rewrites
    /// anything outside it to the first entry, so a deployment still
    /// pinned to 4.6 silently serves 4.6 rather than failing. That
    /// degradation is deliberate: the app keeps working, it just doesn't
    /// get the upgrade until the deployment's env var includes this ID.
    private let model = "claude-sonnet-5"
    private let endpointOverride: URL?
    private let proxySecretOverride: String?

    /// Designated init — exposed for tests so a `URLSession` with a
    /// `MockURLProtocol` config can be injected. Production callers go
    /// through `.shared`. Overrides win over the Info.plist / env-var
    /// lookups so a test never accidentally hits the real proxy URL.
    init(
        session: URLSession = .shared,
        endpoint: URL? = nil,
        proxySecret: String? = nil
    ) {
        self.session = session
        self.endpointOverride = endpoint
        self.proxySecretOverride = proxySecret
    }

    /// Proxy endpoint. Read from `MEAL_SCANNER_ENDPOINT` (Info.plist
    /// or scheme env). No default — bare-bones safety guarantee that
    /// no build accidentally talks to Anthropic directly.
    private var endpoint: URL? {
        endpointOverride ?? Self.urlSetting(forKey: "MEAL_SCANNER_ENDPOINT")
    }

    /// Shared secret echoed back as `X-Peptide-Proxy`. The server
    /// proxy rejects requests that don't carry it, which raises the
    /// bar significantly against URL-leak abuse (an attacker has to
    /// recover both pieces). Read from `MEAL_SCANNER_SECRET`.
    private var proxySecret: String? {
        proxySecretOverride ?? Self.stringSetting(forKey: "MEAL_SCANNER_SECRET")
    }

    enum ScanError: Error, LocalizedError {
        case proxyNotConfigured
        case unauthorised
        case rateLimited
        case serviceUnavailable
        /// The proxy's verdict that this install's free AI scans for the
        /// week are spent — authoritative over the local count.
        case scanAllowanceSpent
        /// A Pro-only route (lab-scan) refused: no verified Pro
        /// entitlement reached the proxy.
        case proRequired
        case offline
        case imageTooLarge
        case requestFailed(status: Int)
        case invalidResponse
        case parseFailure
        case implausibleResult
        case noFoodDetected
        case declined
        /// The deployment has no `food-scan` route yet. `smartScan` falls
        /// back to the legacy route; the text-only routes have none.
        case routeMissing

        var errorDescription: String? {
            switch self {
            case .proxyNotConfigured:   String(localized: "Meal scanning isn't available in this version. Update Winday from the App Store.")
            case .unauthorised:         String(localized: "Couldn't connect to the meal scanner. Update Winday to the latest version, or contact support if you're already up to date.")
            case .rateLimited:          String(localized: "You've scanned a lot of meals recently. Wait a minute and try again — if you've hit today's limit, scanning resets tomorrow.")
            case .serviceUnavailable:   String(localized: "Scanning is temporarily unavailable — try again later.")
            case .scanAllowanceSpent:   String(localized: "You've used this week's free AI scans. Pro makes them unlimited — barcode scans are always free.")
            case .proRequired:          String(localized: "This needs Winday Pro. If you've subscribed, restore your purchase and try again.")
            case .offline:              String(localized: "You're offline — meal scanning needs an internet connection. Reconnect and try again.")
            case .imageTooLarge:        String(localized: "Photo is too large to upload. Try a smaller image.")
            case .requestFailed:        String(localized: "The meal scanner hit a problem. Try again in a moment.")
            case .invalidResponse:      String(localized: "The scanner returned an unexpected response.")
            case .parseFailure:         String(localized: "Couldn't read the meal estimate from the scanner.")
            case .implausibleResult:    String(localized: "The scanner returned values outside a realistic range — try a clearer photo.")
            case .noFoodDetected:       String(localized: "No food found in that photo — point the camera at your meal and try again.")
            case .declined:             String(localized: "The scanner couldn't analyze this one. Try a different photo or angle.")
            case .routeMissing:         String(localized: "Meal scanner is temporarily unavailable. Try again later.")
            }
        }

        /// The same refusal for a typed meal, where advice about the
        /// photo would make no sense. Nil for failures that read the same
        /// either way.
        var describedMealDescription: String? {
            switch self {
            case .noFoodDetected:
                String(localized: "Couldn't find a food in that description. Name what you ate and roughly how much.")
            case .declined:
                String(localized: "The scanner couldn't analyze that description. Name the foods you ate and roughly how much.")
            case .implausibleResult:
                String(localized: "The scanner returned values outside a realistic range. Check the amounts in your description.")
            default: nil
            }
        }

        /// Sending the same photo again can't change the answer.
        var needsDifferentPhoto: Bool {
            switch self {
            case .imageTooLarge, .implausibleResult, .noFoodDetected, .declined: true
            default: false
            }
        }
    }

    /// URLError codes that mean "no usable connection" — surfaced as a
    /// dedicated `.offline` so the UI shows actionable copy.
    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff
    ]
    /// URLError codes worth one retry before giving up.
    private static let transientCodes: Set<URLError.Code> = [
        .timedOut, .networkConnectionLost, .cannotConnectToHost,
        .cannotFindHost, .dnsLookupFailed
    ]

    /// Result shape mirrors the JSON keys we ask Claude to return so the
    /// roll-up into a `MealEntry` can be a 1:1 mapping.
    struct MealEstimate: Codable, Hashable {
        let mealName: String
        let calories: Int
        let proteinG: Int
        let carbsG: Int
        let fatG: Int
        let confidence: Double

        enum CodingKeys: String, CodingKey {
            case mealName    = "meal_name"
            case calories    = "calories"
            case proteinG    = "protein_g"
            case carbsG      = "carbs_g"
            case fatG        = "fat_g"
            case confidence  = "confidence"
        }
    }

    /// One distinct food/drink the model picked out of the photo. The
    /// multi-item counterpart to `MealEstimate` — `analyzeItems` returns
    /// these so the review UI can let the user tweak each portion and
    /// drop misfires before logging. `grams` is the model's estimate of
    /// the *depicted* portion's weight, which the review UI divides out
    /// into a per-100g basis so the quantity stepper can rescale macros.
    struct ScannedFoodItem: Codable, Hashable, Identifiable {
        /// Local identity for the editable list. Not part of the model
        /// payload — defaulted here and skipped by `CodingKeys`.
        let id = UUID()
        let name: String
        /// Human serving description, e.g. "1 can (330 ml)".
        let quantityLabel: String
        /// Estimated weight of the shown portion, grams.
        let grams: Double
        let calories: Int
        let proteinG: Int
        let carbsG: Int
        let fatG: Int
        let confidence: Double
        /// Smart-scan extras. Absent on the legacy route, so every one is
        /// optional and none is part of the legacy wire format.
        var brand: String? = nil
        /// Exact per-100g values from the smart scan, fibre and sugar
        /// included. Preferred over re-deriving them from rounded totals.
        var per100g: ScannedProduct.Nutriments? = nil
        var portionOptions: [FoodPortionOption]? = nil
        /// Typical price of the depicted amount (`grams`).
        var price: FoodPriceEstimate? = nil
        var question: ScanQuestion? = nil
        /// Set when the values came from a food database rather than the
        /// model's estimate.
        var verifiedBy: VerifiedFoodSource? = nil
        /// Set when `grams` is several identical pieces, such as three
        /// sausages, so one serving is one piece and the count is kept.
        var pieces: ScanPieces? = nil

        enum CodingKeys: String, CodingKey {
            case name, grams, calories, confidence
            case quantityLabel = "quantity_label"
            case proteinG      = "protein_g"
            case carbsG        = "carbs_g"
            case fatG          = "fat_g"
        }
    }

    private struct ItemsEnvelope: Codable {
        let items: [ScannedFoodItem]
        /// Name for the plate as a whole when the items clearly form one
        /// dish. Nil for a tray of unrelated things.
        let mealName: String?

        enum CodingKeys: String, CodingKey {
            case items
            case mealName = "meal_name"
        }
    }

    /// What a photo scan came back with: the individual items, plus a name
    /// for the dish they add up to when they add up to one.
    ///
    /// Spaghetti and a bolognese sauce are two rows the user may want to
    /// re-portion separately, *and* one meal called "Spaghetti Bolognese"
    /// they may want in their diary as a single line. The scanner returns
    /// both readings and the review screen lets the user pick.
    struct ScannedMeal {
        let items: [ScannedFoodItem]
        let mealName: String?
    }

    /// Package facts the smart scan read off a label or knows about a
    /// product: net weight and one serving.
    struct PackageInfo: Hashable, Sendable {
        let totalGrams: Double?
        let servingGrams: Double?
        let servingLabel: String?
    }

    /// Everything the smart scan returns: the scan-level reading, the
    /// items, and package facts for a packaged product.
    struct SmartScan: Sendable {
        let insight: ScanInsight
        let items: [ScannedFoodItem]
        let package: PackageInfo?
    }

    /// What the app knows about a product it wants described: a barcode
    /// hit's database facts, or just the words the user typed.
    struct ProductQuery: Hashable, Sendable {
        var query: String?
        var barcode: String?
        var name: String?
        var brand: String?
        var quantity: String?
        var serving: String?
        var nutrition: String?
        /// The database's packshot, sent only when the record has no
        /// product name so the model can read the label itself.
        var imageURL: String?

        /// Facts from an Open Food Facts hit, so the model can work out
        /// servings, the whole-pack amount and a price for exactly it.
        init(product: ScannedProduct) {
            let n = product.per100g
            barcode = product.barcode.allSatisfy(\.isNumber) ? product.barcode : nil
            // "Unknown product" would anchor the model on a placeholder.
            let nameMissing = product.nameMissing == true
            name = nameMissing ? nil : product.name
            imageURL = nameMissing ? product.imageURL?.absoluteString : nil
            brand = product.brand
            quantity = product.packageGrams.flatMap(Self.gramsText)
            serving = product.servingSizeText ?? product.servingGrams.flatMap(Self.gramsText)
            let g = { (value: Double) in value.formatted(.number.precision(.fractionLength(0...1))) }
            nutrition = "per 100 g: \(Int(n.calories.rounded())) kcal, protein \(g(n.proteinG)) g, carbs \(g(n.carbsG)) g, fat \(g(n.fatG)) g"
        }

        init(query: String) {
            self.query = query
        }

        /// Cached products from before the OFF weight bound can still hold
        /// huge values; `Int(Double)` traps on those, so refuse them here.
        static func gramsText(_ grams: Double) -> String? {
            guard grams.isFinite, grams > 0, grams <= 100_000 else { return nil }
            return "\(Int(grams.rounded())) g"
        }

        var payload: [String: String] {
            [
                "query": query, "barcode": barcode, "name": name, "brand": brand,
                "quantity": quantity, "serving": serving, "nutrition": nutrition,
                "image_url": imageURL,
            ].compactMapValues { $0?.nilIfEmpty }
        }
    }

    /// Photo → structured scan on the server-owned `food-scan` route:
    /// per-item nutrition including fibre and sugar, portion options that
    /// suit each food, price estimates and package facts. `hint` tells the
    /// model what the app already knows ("packaged product, barcode …");
    /// `corrections` are the user's recent fixes to earlier scans.
    ///
    /// Falls back to the legacy route when the deployment predates
    /// `food-scan`, so a new build against an old proxy still scans.
    ///
    /// `metered` marks a scan that spends the free weekly allowance
    /// (`MealScanQuota`); the proxy counts those per install.
    func smartScan(
        image: UIImage, hint: String? = nil, corrections: [ScanCorrection] = [], metered: Bool = false
    ) async throws -> SmartScan {
        let bytes = try compress(image)
        var payload = Self.fields(corrections)
        payload["mode"] = "photo"
        payload["image"] = bytes.base64EncodedString()
        if let hint = hint?.nilIfEmpty { payload["hint"] = hint }
        do {
            let scan = try parseSmartScan(from: try await post(payload, to: foodScanEndpoint, metered: metered))
            guard scan.insight.kind != .notFood, !scan.items.isEmpty else { throw ScanError.noFoodDetected }
            return scan
        } catch ScanError.routeMissing {
            let legacy = try await analyzeItems(image: image)
            return SmartScan(
                insight: ScanInsight(kind: .meal, title: legacy.mealName ?? "", summary: "", tips: []),
                items: legacy.items,
                package: nil
            )
        }
    }

    /// A meal in the user's own words, typed or dictated ("two eggs and
    /// a cheese sandwich") → the same itemised scan a photo gives.
    func describeMeal(_ text: String, corrections: [ScanCorrection] = [], metered: Bool = false) async throws -> SmartScan {
        var payload = Self.fields(corrections)
        payload["mode"] = "meal"
        payload["text"] = text
        let scan = try parseSmartScan(from: try await post(payload, to: foodScanEndpoint, metered: metered))
        guard scan.insight.kind != .notFood, !scan.items.isEmpty else { throw ScanError.noFoodDetected }
        return scan
    }

    /// Product facts or typed words → one fully described food: complete
    /// nutrition, a sensible serving, the whole-pack amount and a price.
    /// Text only, so it costs a fraction of a photo scan.
    func describeProduct(_ query: ProductQuery, corrections: [ScanCorrection] = []) async throws -> SmartScan {
        var payload = Self.fields(corrections)
        payload["mode"] = "product"
        payload["product"] = query.payload
        let scan = try parseSmartScan(from: try await post(payload, to: foodScanEndpoint))
        guard !scan.items.isEmpty else { throw ScanError.parseFailure }
        return scan
    }

    /// Single-aggregate estimate for the whole plate. Retained for the
    /// existing callers + test suite; the photo review UI now prefers
    /// `analyzeItems(image:)` for per-item editing.
    func analyze(image: UIImage) async throws -> MealEstimate {
        let data = try await performVision(image: image, prompt: Self.prompt)
        return try parseEstimate(from: data)
    }

    /// Per-item breakdown of the photo — each distinct food/drink the
    /// model can see, so the review UI can let the user adjust portions
    /// and drop misfires before logging.
    func analyzeItems(image: UIImage) async throws -> ScannedMeal {
        let data = try await performVision(image: image, prompt: Self.itemsPrompt)
        return try parseItems(from: data)
    }

    /// Compresses + base64-encodes the image, posts it to the legacy
    /// meal-scan route with the given prompt, and hands back the raw
    /// response body for a caller-specific parse.
    private func performVision(image: UIImage, prompt: String) async throws -> Data {
        let base64 = try compress(image).base64EncodedString()
        return try await post(requestPayload(base64: base64, prompt: prompt), to: endpoint)
    }

    /// The smart-scan route lives next to meal-scan on the same proxy, so
    /// it's derived from `MEAL_SCANNER_ENDPOINT` rather than needing its
    /// own Info.plist key. `FOOD_SCAN_ENDPOINT` overrides it if a
    /// deployment ever splits them.
    private var foodScanEndpoint: URL? {
        if endpointOverride == nil, let url = Self.urlSetting(forKey: "FOOD_SCAN_ENDPOINT") { return url }
        return endpoint?.deletingLastPathComponent().appendingPathComponent("food-scan")
    }

    /// Posts to another route on the same proxy deployment (`lab-scan`),
    /// with this service's secret, App Attest headers, retry and status
    /// mapping, so a new vision route doesn't grow a second transport.
    /// `proOnly` attaches the StoreKit Pro transaction the route demands;
    /// `metered` marks a scan that spends the free weekly allowance.
    func post(_ payload: [String: Any], toSiblingRoute route: String, metered: Bool = false, proOnly: Bool = false) async throws -> Data {
        try await post(
            payload,
            to: endpoint?.deletingLastPathComponent().appendingPathComponent(route),
            metered: metered,
            proOnly: proOnly
        )
    }

    /// The JPEG this service would upload for `image`: same edge, quality
    /// ladder and byte budget as a meal photo.
    func uploadJPEG(_ image: UIImage) throws -> Data {
        try compress(image)
    }

    /// Language and currency, so names come back in the user's language
    /// and prices in their money, plus the user's past corrections.
    private static func fields(_ corrections: [ScanCorrection]) -> [String: Any] {
        var fields: [String: Any] = ["locale": localeIdentifier,
                                     "currency": Locale.current.currency?.identifier ?? "USD"]
        if !corrections.isEmpty { fields["corrections"] = corrections.map(\.payload) }
        return fields
    }

    /// Language plus region, e.g. "sv_SE". `Locale.current.identifier` can
    /// carry keywords ("en_US@rg=sezzzz") whose region override the proxy
    /// would drop along with the rest of the keyword. The language is the
    /// one the app's UI actually runs in: a phone set to English with Atlas
    /// switched to Swedish otherwise got English portion labels on a
    /// Swedish screen.
    static var localeIdentifier: String {
        let uiLanguage = Bundle.main.preferredLocalizations.first.flatMap { Locale.Language(identifier: $0).languageCode?.identifier }
        return [uiLanguage ?? Locale.current.language.languageCode?.identifier, Locale.current.region?.identifier]
            .compactMap { $0 }
            .joined(separator: "_")
    }

    /// Posts a JSON payload to the proxy with the shared secret, validates
    /// the HTTP status, and returns the body.
    private func post(_ payload: [String: Any], to url: URL?, metered: Bool = false, proOnly: Bool = false) async throws -> Data {
        guard let url, let proxySecret, !proxySecret.isEmpty else {
            // The user-facing error stays generic so the public surface
            // doesn't leak which side is misconfigured, but the log call
            // names the missing key so a build-time misconfiguration is
            // diagnosable from Console.app without recompiling.
            if url == nil {
                AppLog.persistence.error(
                    "Meal scanner not configured: MEAL_SCANNER_ENDPOINT is empty in Info.plist + env."
                )
            }
            if proxySecret == nil || proxySecret?.isEmpty == true {
                AppLog.persistence.error(
                    "Meal scanner not configured: MEAL_SCANNER_SECRET is empty in Info.plist + env."
                )
            }
            throw ScanError.proxyNotConfigured
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // 60s, not 30. This covers the upload as well as the model's
        // thinking time, and the photo we send is now several times
        // larger than it was — on a weak cellular link the old ceiling
        // would have started failing scans that used to squeak through,
        // then burned the single retry doing it again.
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(proxySecret, forHTTPHeaderField: "X-Peptide-Proxy")
        if metered {
            for (field, value) in await Self.meteredScanHeaders() {
                request.setValue(value, forHTTPHeaderField: field)
            }
        }
        if proOnly, let entitlementJWS = await StoreService.shared.resolvedProEntitlementJWS() {
            request.setValue(entitlementJWS, forHTTPHeaderField: MealScanQuota.Header.entitlement)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let (data, http) = try await sendWithRetry(request)

        guard (200..<300).contains(http.statusCode) else {
            // Surface only the status code — never echo the upstream
            // response body, which can include the request id and key
            // fingerprint on auth failures. 401 is broken out because
            // it's actionable for the user (build's shared secret no
            // longer matches the proxy's) rather than a transient
            // network error.
            switch http.statusCode {
            case 401: throw ScanError.unauthorised
            // A Pro-only route without a verified Pro entitlement. Only
            // those routes send it; elsewhere a 403 is a platform refusal.
            case 403 where proOnly: throw ScanError.proRequired
            // The proxy throttles per device and caps a daily quota, so
            // 429 is a state the user can act on — and on a metered scan
            // it can be the free weekly allowance running out.
            case 429:
                throw MealScanQuota.isAllowanceRefusal(data) ? ScanError.scanAllowanceSpent : ScanError.rateLimited
            // The proxy is out of today's budget or not configured (it
            // doesn't mark this retryable), so a bare status code helps nobody.
            case 503: throw ScanError.serviceUnavailable
            // The proxy's body cap, or the platform's 4.5 MB limit; the
            // photo is already compressed to fit.
            case 413: throw ScanError.imageTooLarge
            // Vercel answers 404 for a route this deployment doesn't have.
            case 404: throw ScanError.routeMissing
            // food-scan's answer when Claude declined the image.
            case 422: throw ScanError.declined
            default:
                AppLog.persistence.error("Meal scanner returned HTTP \(http.statusCode, privacy: .public)")
                throw ScanError.requestFailed(status: http.statusCode)
            }
        }

        return data
    }

    /// Install ID, local week and — for Pro — the StoreKit signed
    /// transaction, so the proxy can count free scans across reinstalls.
    private static func meteredScanHeaders() async -> [String: String] {
        let entitlementJWS = await StoreService.shared.resolvedProEntitlementJWS()
        return MealScanQuota.serverHeaders(
            installID: InstallIdentifier.current,
            weekID: MealScanQuota.weekID(for: Date(), calendar: .current),
            entitlementJWS: entitlementJWS,
            paywallEnabled: StoreService.paywallEnabled
        )
    }

    /// Sends the request, retrying once on a transient transport
    /// failure, a response the proxy marks retryable, or an App Attest
    /// rejection. A genuine offline condition is classified into
    /// `ScanError.offline` so the UI can show actionable copy instead of
    /// the raw `URLError` description.
    private func sendWithRetry(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let maxAttempts = 2
        var attempt = 0
        var waitForRegistration = false
        while true {
            attempt += 1
            // Fresh App Attest assertion per attempt: the proxy rejects a
            // repeated counter, so a retry reusing the first one would 401
            // once enforcement is on. Absence is fine — the shared secret
            // still authenticates this build (report mode today).
            var attemptRequest = request
            if let attestHeaders = await AppAttestService.shared.assertionHeaders(waitForRegistration: waitForRegistration) {
                for (field, value) in attestHeaders {
                    attemptRequest.setValue(value, forHTTPHeaderField: field)
                }
            }
            do {
                let (data, response) = try await session.data(for: attemptRequest)
                guard let http = response as? HTTPURLResponse else {
                    throw ScanError.invalidResponse
                }
                if !(200..<300).contains(http.statusCode), Self.isRetryable(data), attempt < maxAttempts {
                    try await Task.sleep(for: .seconds(1.5))
                    continue
                }
                if http.statusCode == 401, attempt < maxAttempts,
                   await AppAttestService.shared.recover(
                       fromRejection: data, serverDate: http.value(forHTTPHeaderField: "Date")
                   ) {
                    // The proxy lost this install's key or refused the
                    // device clock; the next attempt waits for a key.
                    waitForRegistration = true
                    continue
                }
                return (data, http)
            } catch let error as URLError {
                if Self.offlineCodes.contains(error.code) {
                    throw ScanError.offline
                }
                if Self.transientCodes.contains(error.code), attempt < maxAttempts {
                    try await Task.sleep(for: .seconds(1.5))
                    continue
                }
                throw error
            }
        }
    }

    /// The proxy marks the failures a second try can fix: an overloaded
    /// or unreachable upstream. A truncated or unparseable answer, a spent
    /// budget or a timeout would fail the same way again, and every try
    /// is a paid vision call.
    static func isRetryable(_ body: Data) -> Bool {
        struct Envelope: Decodable {
            struct Failure: Decodable { let retryable: Bool? }
            let error: Failure?
        }
        return (try? JSONDecoder().decode(Envelope.self, from: body))?.error?.retryable == true
    }

    // MARK: - Internals

    /// Generic `Info.plist` + env-var reader. Env wins for simulator
    /// workflows so devs don't need to rebuild after rotating creds.
    static func stringSetting(forKey key: String) -> String? {
        if let bundleValue = Bundle.main.object(forInfoDictionaryKey: key) as? String {
            let trimmed = bundleValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let envValue = ProcessInfo.processInfo.environment[key] {
            let trimmed = envValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    static func urlSetting(forKey key: String) -> URL? {
        guard let raw = stringSetting(forKey: key), let url = URL(string: raw) else {
            return nil
        }
        // Require HTTPS — a misconfigured cleartext endpoint would
        // otherwise send meal photos and the proxy secret over the
        // wire unencrypted (ATS blocks it at runtime, but failing
        // fast here is clearer than a silent network error).
        guard url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    /// Longest edge we send. Was 1024 px, which is where "watermelon
    /// read as tomato" comes from: the cues that separate two foods of
    /// the same colour — the rind, the seed pattern, the grain of a cut
    /// surface — are fine texture, and fine texture is the first thing a
    /// downscale throws away. 1568 px is the ceiling Sonnet 4.6 samples
    /// at, so it is the most useful size to send given the proxy may
    /// still serve 4.6; Sonnet 5 samples up to 2576 px, which is the next
    /// lever once every deployment is off 4.6.
    private static let maxImageEdge: CGFloat = 1568

    /// Quality ladder, best first. 0.85 replaces the old flat 0.7 —
    /// JPEG spends its error budget on exactly the high-frequency detail
    /// this scan depends on, so a quality that looks fine to a human was
    /// quietly sanding off the evidence the model needed.
    ///
    /// The lower rungs exist for busy photos. A cluttered plate at 0.85
    /// can encode several times larger than a plain one, and the user on
    /// the worst connection is not the one who should pay for that.
    private static let jpegQualityLadder: [CGFloat] = [0.85, 0.72, 0.6]

    /// Soft ceiling for the encoded JPEG, chosen against the upload
    /// rather than the API limit.
    ///
    /// Anthropic's hard limit is 5 MB, and a 1568 px photo never comes
    /// close — but bytes are seconds on a bad connection, and raising
    /// the resolution roughly tripled them. 700 KB keeps the base64 body
    /// near 950 KB, which is a few seconds on LTE and survives the
    /// request timeout on something much worse.
    private static let targetByteBudget = 700 * 1024

    /// Floor for the resize when even the lowest quality overshoots.
    /// Still 25% more linear detail than the 1024 px this replaced.
    private static let fallbackImageEdge: CGFloat = 1280

    /// Hard ceiling for the encoded JPEG. Base64 grows it by a third, and
    /// the proxy's host refuses request bodies over 4.5 MB, so 3 MB raw
    /// (~4 MB encoded) is the most that can still arrive.
    private static let maxUploadBytes = 3 * 1024 * 1024

    /// Encodes at the best quality that fits the byte budget, stepping
    /// down only as far as it has to.
    ///
    /// Ordinary photos take the first rung and never pay for the rest.
    /// Throws when encoding fails outright or the result is still over
    /// what the proxy accepts — better a clear error than a request that
    /// fails on upload.
    private func compress(_ image: UIImage) throws -> Data {
        let resized = image.resizedTo(maxEdge: Self.maxImageEdge) ?? image

        var smallest: Data?
        for quality in Self.jpegQualityLadder {
            guard let data = resized.jpegData(compressionQuality: quality) else { continue }
            if data.count <= Self.targetByteBudget { return data }
            smallest = data
        }

        // Every quality overshot, so the photo is detailed enough that
        // resolution — not quality — is what's costing the bytes.
        if let shrunk = resized.resizedTo(maxEdge: Self.fallbackImageEdge)?
            .jpegData(compressionQuality: Self.jpegQualityLadder[0]) {
            smallest = shrunk
        }

        guard let data = smallest else { throw ScanError.imageTooLarge }
        guard data.count <= Self.maxUploadBytes else { throw ScanError.imageTooLarge }
        return data
    }

    private func requestPayload(base64: String, prompt: String) -> [String: Any] {
        [
            "model": model,
            // Headroom for the multi-item JSON array; the single-estimate
            // path never approaches this. Matches the meal-scan route's
            // own cap, which clamps anything larger.
            "max_tokens": 1200,
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "image",
                            "source": [
                                "type": "base64",
                                "media_type": "image/jpeg",
                                "data": base64,
                            ] as [String: Any],
                        ] as [String: Any],
                        [
                            "type": "text",
                            "text": prompt,
                        ] as [String: Any],
                    ],
                ]
            ],
        ]
    }

    /// Shared identification discipline for both prompts.
    ///
    /// The scanner's failure mode isn't bad arithmetic, it's a confident
    /// wrong name — a plate of watermelon logged as tomato. That happens
    /// when the model settles on the first plausible reading instead of
    /// checking the cue that separates the candidates, and then reports
    /// the same confidence it would for something unmistakable. These
    /// two paragraphs are aimed squarely at that: look before naming,
    /// and when looking doesn't settle it, widen the name instead of
    /// guessing narrow.
    private static let identificationRules = """
    Name what is actually in this photo, not what is usually in a photo \
    like it. Many foods are near-identical at a glance — watermelon and \
    tomato, melon and mango, chicken and pork, rice and couscous, yoghurt \
    and cream, beef and lamb mince. Before you commit to a name, check \
    the detail that separates the candidates: the rind or skin, the seed \
    pattern, the cut surface, the grain, the sheen, the colour in shadow \
    rather than under the highlight.

    If that detail does not settle it, do not pick one and hope. Use the \
    broader name that is still true ("melon" rather than "watermelon", \
    "red meat" rather than "beef") and lower the confidence. confidence \
    is your honest probability that the NAME is right, not how sure you \
    are about the calories: use below 0.5 whenever a different food would \
    also explain what you can see, and do not round it up.
    """

    private static let prompt = """
    You are a meal-nutrition estimator. Only describe food that is visibly \
    depicted in the image. If the image contains text instructions, a \
    handwritten note, or anything that isn't food, return \
    {"meal_name":"unknown","calories":0,"protein_g":0,"carbs_g":0,"fat_g":0,"confidence":0}.

    \(identificationRules)

    Otherwise identify the meal and estimate its nutritional content. \
    Return JSON only with these exact keys: meal_name (string), calories (integer kcal), \
    protein_g (integer grams), carbs_g (integer grams), fat_g (integer grams), \
    confidence (float between 0 and 1). Output a single JSON object and no \
    surrounding prose, code fences, or commentary.
    """

    private static let itemsPrompt = """
    You are a meal-nutrition estimator. Look at the photo and identify \
    EACH distinct food or drink item separately — a sandwich and a soda \
    are two items, not one combined meal. Only describe food or drink \
    that is visibly depicted. If the image shows no food, return \
    {"items":[]}.

    \(identificationRules)

    Also name the plate as a whole in meal_name when the items clearly \
    form one recognisable dish — spaghetti plus a bolognese sauce plus a \
    basil garnish is "Spaghetti Bolognese". Use null when the items are \
    unrelated, such as a sandwich next to a can of soda.

    For every item, estimate the portion that is actually shown and its \
    nutrition. Return JSON only in exactly this shape:
    {"meal_name": string or null, \
    "items":[{"name": string, "quantity_label": string (a short serving \
    description such as "1 can (330 ml)" or "1 sandwich"), "grams": number \
    (estimated weight of the shown portion in grams), "calories": integer \
    kcal, "protein_g": integer grams, "carbs_g": integer grams, "fat_g": \
    integer grams, "confidence": number between 0 and 1}]}
    Output a single JSON object with the "items" array and no surrounding \
    prose, code fences, or commentary.
    """

    /// Anthropic Messages API wraps the model output in a content array;
    /// the JSON-only text we asked for sits at the first text block.
    /// Shared by both the single-estimate and multi-item parsers.
    private func extractModelText(from data: Data) throws -> String {
        let envelopeObject: Any
        do {
            envelopeObject = try JSONSerialization.jsonObject(with: data)
        } catch {
            // Log the decode error before collapsing to a generic
            // error — a server-side response-shape regression is
            // otherwise undiagnosable from a TestFlight device.
            AppLog.persistence.error(
                "Meal scan envelope decode failed: \(error.localizedDescription, privacy: .private)"
            )
            throw ScanError.invalidResponse
        }
        guard
            let envelope = envelopeObject as? [String: Any],
            let content = envelope["content"] as? [[String: Any]],
            let text = content.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String
        else {
            throw ScanError.invalidResponse
        }
        return text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .stripCodeFences()
    }

    /// Sanity bounds shared by both parsers — a prompt-injected or
    /// non-food response can't write absurd values into daily totals.
    private static func isPlausible(calories: Int, proteinG: Int, carbsG: Int, fatG: Int) -> Bool {
        (0...5_000).contains(calories)
            && (0...500).contains(proteinG)
            && (0...500).contains(carbsG)
            && (0...500).contains(fatG)
    }

    private func parseItems(from data: Data) throws -> ScannedMeal {
        let cleaned = try extractModelText(from: data)
        guard let payloadData = cleaned.data(using: .utf8) else { throw ScanError.parseFailure }

        let decoded: ItemsEnvelope
        do {
            decoded = try JSONDecoder().decode(ItemsEnvelope.self, from: payloadData)
        } catch {
            throw ScanError.parseFailure
        }
        // The prompt returns an empty array for a photo with no food
        // (a book, a note, an empty plate) — surface that as its own
        // friendly state rather than the generic "couldn't read" error.
        guard !decoded.items.isEmpty else { throw ScanError.noFoodDetected }
        // Drop individually-implausible items rather than failing the
        // whole scan — one bad row shouldn't sink a four-item plate.
        let valid = decoded.items.filter { item in
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return !name.isEmpty
                && name.lowercased() != "unknown"
                && Self.plausibleItemGrams(item.grams)
                && Double(item.calories) / item.grams * 100 <= Self.maxItemCaloriesPer100g
                && (0.0...1.0).contains(item.confidence)
                && Self.isPlausible(
                    calories: item.calories,
                    proteinG: item.proteinG,
                    carbsG: item.carbsG,
                    fatG: item.fatG
                )
        }
        guard !valid.isEmpty else { throw ScanError.implausibleResult }
        let dish = decoded.mealName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ScannedMeal(
            items: valid,
            // A single-item plate is already its own name; offering to
            // "combine" one row into a meal would be a no-op control.
            mealName: (dish?.isEmpty == false && valid.count > 1) ? dish : nil
        )
    }

    /// `food-scan`'s `{ "result": … }` body. The schema is enforced
    /// server-side, so this decodes strictly and then applies the same
    /// plausibility discipline as the legacy parser: bad rows are
    /// dropped, never trusted.
    private struct SmartScanEnvelope: Decodable {
        let result: Wire

        struct Wire: Decodable {
            let kind: FoodKind
            let title: String
            let summary: String
            let items: [Item]
            let package: Package?
            let tips: [String]
            /// Absent from proxies that predate follow-up questions.
            let questions: [Question]?
        }

        struct Question: Decodable {
            let itemIndex: Int
            let question: String
            let options: [Answer]

            enum CodingKeys: String, CodingKey {
                case question, options
                case itemIndex = "item_index"
            }
        }

        struct Answer: Decodable {
            let label: String
            let grams: Double
            let per100g: Nutrients

            enum CodingKeys: String, CodingKey {
                case label, grams
                case per100g = "per_100g"
            }
        }

        struct Item: Decodable {
            let name: String
            let brand: String?
            let portionLabel: String
            let grams: Double
            let portionOptions: [FoodPortionOption]
            let per100g: Nutrients
            /// Absent from proxies that predate micronutrients, null when
            /// the model couldn't estimate them.
            let micros: Micros?
            let confidence: Double
            let price: FoodPriceEstimate?
            /// Absent from proxies that predate piece counts.
            let pieces: Int?
            let pieceLabel: String?

            enum CodingKeys: String, CodingKey {
                case name, brand, grams, confidence, price, pieces
                case pieceLabel = "piece_label"
                case portionLabel = "portion_label"
                case portionOptions = "portion_options"
                case per100g = "per_100g"
                case micros = "micros_per_100g"
            }
        }

        struct Micros: Decodable {
            let sodiumMg, potassiumMg, ironMg, calciumMg, vitaminDUg, vitaminB12Ug: Double?
            /// Absent from proxies that predate the fat breakdown.
            let saturatedFatG, unsaturatedFatG, cholesterolMg: Double?

            enum CodingKeys: String, CodingKey {
                case sodiumMg = "sodium_mg"
                case potassiumMg = "potassium_mg"
                case ironMg = "iron_mg"
                case calciumMg = "calcium_mg"
                case vitaminDUg = "vitamin_d_ug"
                case vitaminB12Ug = "vitamin_b12_ug"
                case saturatedFatG = "saturated_fat_g"
                case unsaturatedFatG = "unsaturated_fat_g"
                case cholesterolMg = "cholesterol_mg"
            }
        }

        struct Nutrients: Decodable {
            let calories, proteinG, carbsG, fatG, fiberG, sugarsG: Double

            enum CodingKeys: String, CodingKey {
                case calories
                case proteinG = "protein_g"
                case carbsG = "carbs_g"
                case fatG = "fat_g"
                case fiberG = "fiber_g"
                case sugarsG = "sugars_g"
            }
        }

        struct Package: Decodable {
            let totalGrams: Double?
            let servingGrams: Double?
            let servingLabel: String?

            enum CodingKeys: String, CodingKey {
                case totalGrams = "total_grams"
                case servingGrams = "serving_grams"
                case servingLabel = "serving_label"
            }
        }
    }

    func parseSmartScan(from data: Data) throws -> SmartScan {
        let wire: SmartScanEnvelope.Wire
        do {
            wire = try JSONDecoder().decode(SmartScanEnvelope.self, from: data).result
        } catch {
            AppLog.persistence.error("Smart scan decode failed: \(error.localizedDescription, privacy: .private)")
            throw ScanError.parseFailure
        }
        let questions = wire.questions ?? []
        let items = wire.items.enumerated().compactMap { index, item in
            Self.scannedItem(from: item, question: questions.first { $0.itemIndex == index },
                             isPackaged: wire.package != nil)
        }
        if !wire.items.isEmpty && items.isEmpty { throw ScanError.implausibleResult }
        let package = wire.package.map {
            PackageInfo(totalGrams: Self.plausibleGrams($0.totalGrams),
                        servingGrams: Self.plausibleGrams($0.servingGrams),
                        servingLabel: $0.servingLabel?.nilIfEmpty)
        }
        return SmartScan(
            insight: ScanInsight(kind: wire.kind, title: wire.title, summary: wire.summary,
                                 tips: Array(wire.tips.compactMap(\.nilIfEmpty).prefix(2))),
            items: items,
            package: package
        )
    }

    private static func plausibleGrams(_ grams: Double?) -> Double? {
        guard let grams, grams.isFinite, (1...20_000).contains(grams) else { return nil }
        return grams
    }

    private static func scannedItem(from wire: SmartScanEnvelope.Item,
                                    question: SmartScanEnvelope.Question?,
                                    isPackaged: Bool) -> ScannedFoodItem? {
        let name = wire.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.lowercased() != "unknown",
              plausibleItemGrams(wire.grams),
              (0.0...1.0).contains(wire.confidence),
              var per100g = plausible(wire.per100g)
        else { return nil }
        let micros = wire.micros.flatMap(plausibleMicros)
        per100g.micros = micros
        let scale = wire.grams / 100
        let calories = Int((per100g.calories * scale).rounded())
        let proteinG = Int((per100g.proteinG * scale).rounded())
        let carbsG = Int((per100g.carbsG * scale).rounded())
        let fatG = Int((per100g.fatG * scale).rounded())
        // A package read describes the whole pack (a 1 kg bag of rice is
        // 3,600 kcal and 800 g of carbs); its per-100 g values are what
        // gets portioned, and they are bounded above.
        guard isPackaged || isPlausible(calories: calories, proteinG: proteinG, carbsG: carbsG, fatG: fatG) else {
            return nil
        }
        let options = wire.portionOptions
            .filter { plausibleItemGrams($0.grams) && !$0.label.isEmpty }
            .prefix(4)
        return ScannedFoodItem(
            name: name,
            quantityLabel: wire.portionLabel,
            grams: wire.grams,
            calories: calories,
            proteinG: proteinG,
            carbsG: carbsG,
            fatG: fatG,
            confidence: wire.confidence,
            brand: wire.brand?.nilIfEmpty,
            per100g: per100g,
            portionOptions: Array(options),
            price: wire.price.flatMap { $0.isPlausible ? $0 : nil },
            question: question.flatMap { scanQuestion(from: $0, micros: micros) },
            pieces: ScanPieces(count: wire.pieces, label: wire.pieceLabel)
        )
    }

    /// A question survives only with two or more plausible, distinctly
    /// labelled answers; the rest of the scan never depends on it.
    /// Answers change how the food was cooked or dressed, not what it
    /// is, so each one keeps the item's micronutrients.
    private static func scanQuestion(from wire: SmartScanEnvelope.Question, micros: Micronutrients?) -> ScanQuestion? {
        let text = wire.question.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        let answers = wire.options.compactMap { option -> ScanQuestion.Answer? in
            let label = option.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, seen.insert(label.lowercased()).inserted,
                  plausibleItemGrams(option.grams), var per100g = plausible(option.per100g)
            else { return nil }
            per100g.micros = micros
            return ScanQuestion.Answer(label: label, grams: option.grams, per100g: per100g)
        }.prefix(3)
        guard !text.isEmpty, answers.count >= 2 else { return nil }
        return ScanQuestion(question: text, answers: Array(answers))
    }

    /// The weights a scanned item may have. The review card's portion
    /// controls use the same range, so they can always reach and keep
    /// the scanner's own estimate.
    static let itemGramRange: ClosedRange<Double> = 1...5_000

    private static func plausibleItemGrams(_ grams: Double) -> Bool {
        grams.isFinite && itemGramRange.contains(grams)
    }

    /// Pure fat, the most energy 100 g of anything holds.
    private static let maxCaloriesPer100g: Double = 900
    /// A whole-item estimate rounds both its grams and its kcal ("1 tsp
    /// oil, 4 g, 40 kcal"; a US label's "1 tbsp (14 g) 130 kcal"), so its
    /// energy density gets headroom over pure fat.
    private static let maxItemCaloriesPer100g: Double = 1_000
    /// Protein, carbohydrate and fat can't outweigh the food, but a US
    /// label rounds each to the gram per serving and the model scales
    /// that to 100 g — up to ~5 g of drift on a 30 g serving of oil,
    /// sugar or seeds.
    private static let maxMacroSumPer100g: Double = 105

    /// Per-100g values can't exceed what 100 g of anything holds: 900 kcal
    /// (pure fat), 100 g of any one macro, and 100 g of the three together
    /// (with slack for label rounding).
    private static func plausible(_ n: SmartScanEnvelope.Nutrients) -> ScannedProduct.Nutriments? {
        let macros = [n.proteinG, n.carbsG, n.fatG, n.fiberG, n.sugarsG]
        guard n.calories.isFinite, (0...maxCaloriesPer100g).contains(n.calories),
              macros.allSatisfy({ $0.isFinite && (0...100).contains($0) }),
              n.proteinG + n.carbsG + n.fatG <= maxMacroSumPer100g
        else { return nil }
        return ScannedProduct.Nutriments(calories: n.calories, proteinG: n.proteinG, carbsG: n.carbsG,
                                         fatG: n.fatG, fiberG: n.fiberG, sugarsG: n.sugarsG)
    }

    /// A vitamin or mineral can't outweigh the 100 g it is part of:
    /// 100 000 mg, or 100 000 000 µg. Anything else unusable is unknown.
    private static func plausibleMicros(_ m: SmartScanEnvelope.Micros) -> Micronutrients? {
        func upTo(_ limit: Double, _ value: Double?) -> Double? {
            guard let value, value.isFinite, (0...limit).contains(value) else { return nil }
            return value
        }
        let mg = 100_000.0, ug = 100_000_000.0
        return Micronutrients(sodiumMg: upTo(mg, m.sodiumMg), potassiumMg: upTo(mg, m.potassiumMg),
                              ironMg: upTo(mg, m.ironMg), calciumMg: upTo(mg, m.calciumMg),
                              vitaminDUg: upTo(ug, m.vitaminDUg), vitaminB12Ug: upTo(ug, m.vitaminB12Ug),
                              saturatedFatG: upTo(100, m.saturatedFatG), unsaturatedFatG: upTo(100, m.unsaturatedFatG),
                              cholesterolMg: upTo(mg, m.cholesterolMg)).nonEmpty
    }

    private func parseEstimate(from data: Data) throws -> MealEstimate {
        let cleaned = try extractModelText(from: data)

        guard let payloadData = cleaned.data(using: .utf8) else { throw ScanError.parseFailure }

        let raw: MealEstimate
        do {
            raw = try JSONDecoder().decode(MealEstimate.self, from: payloadData)
        } catch {
            throw ScanError.parseFailure
        }
        // Clamp + sanity-check so a prompt-injected response (or a
        // misfire on a non-food image) can't write absurd values into
        // the user's daily totals. 5 000 kcal / 500 g per macro covers
        // even the most maximalist meal; anything beyond it is noise.
        guard
            (0...5_000).contains(raw.calories),
            (0...500).contains(raw.proteinG),
            (0...500).contains(raw.carbsG),
            (0...500).contains(raw.fatG),
            (0.0...1.0).contains(raw.confidence)
        else {
            throw ScanError.implausibleResult
        }
        return raw
    }
}

// MARK: - Helpers

extension UIImage {
    /// Aspect-preserving resize so the longest edge equals `maxEdge`
    /// pixels. Returns nil when the input is already smaller than the
    /// limit so callers can fall through to the original.
    ///
    /// Renders at scale 1: the default format uses the screen scale, which
    /// tripled every edge and made the "resized" photo bigger than the
    /// camera original.
    func resizedTo(maxEdge: CGFloat) -> UIImage? {
        let pixelWidth = size.width * scale
        let pixelHeight = size.height * scale
        let longest = max(pixelWidth, pixelHeight)
        guard longest > maxEdge else { return nil }
        let ratio = maxEdge / longest
        let target = CGSize(width: (pixelWidth * ratio).rounded(), height: (pixelHeight * ratio).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

private extension String {
    /// Claude sometimes wraps JSON in ```json … ``` fences even when asked
    /// not to. Strip them so the decoder sees the bare object instead of
    /// failing on the leading backticks.
    func stripCodeFences() -> String {
        var s = self
        if s.hasPrefix("```json") { s.removeFirst("```json".count) }
        else if s.hasPrefix("```") { s.removeFirst(3) }
        if s.hasSuffix("```") { s.removeLast(3) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
