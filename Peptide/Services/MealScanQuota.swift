import Foundation

/// Weekly allowance of AI meal-photo scans on the free tier. Every photo
/// scan is a paid vision call through the proxy, so free users get
/// `freeScansPerWeek` successful scans per ISO week (Monday start, in the
/// user's time zone); Pro is unlimited. Every AI vision read is metered:
/// meal photos and typed meals, a package photo read for an unknown
/// barcode, a custom-food label fill, and fridge and grocery scans.
/// Barcode lookups and on-device label text are not. Nothing is metered
/// while the paywall is off, since every user is then unlimited.
///
/// Counts live in UserDefaults under one key per week
/// (`mealScanCount-2026-W39`), so a new week starts at zero without a
/// reset job. That count is for instant UI only: UserDefaults is wiped
/// on reinstall, so the proxy keeps the authoritative count per Keychain
/// install ID (see `serverHeaders`) and its `scan_quota` refusal wins.
enum MealScanQuota {
    static let freeScansPerWeek = 3
    private static let keyPrefix = "mealScanCount-"

    /// Scans left this week, or `nil` when the user is unlimited.
    static func remaining(count: Int, isPro: Bool) -> Int? {
        guard !isPro else { return nil }
        return max(0, freeScansPerWeek - count)
    }

    /// Storage key for the ISO week containing `date`. ISO rules (Monday
    /// first, week 1 holds the first Thursday) keep the boundary the same
    /// for every locale; only the time zone comes from `calendar`, so the
    /// week turns over at the user's local midnight on Monday.
    static func weekKey(for date: Date, calendar: Calendar) -> String {
        keyPrefix + weekID(for: date, calendar: calendar)
    }

    /// The ISO week alone (`2026-W39`). Sent to the proxy so its counter
    /// turns over at the same local Monday midnight as this one.
    static func weekID(for date: Date, calendar: Calendar) -> String {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        let parts = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        let year = parts.yearForWeekOfYear ?? 0
        let week = parts.weekOfYear ?? 0
        return String(format: "%04d-W%02d", year, week)
    }

    static func count(
        on date: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) -> Int {
        defaults.integer(forKey: weekKey(for: date, calendar: calendar))
    }

    static func remainingThisWeek(
        isPro: Bool,
        on date: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) -> Int? {
        remaining(count: count(on: date, calendar: calendar, defaults: defaults), isPro: isPro)
    }

    /// Called only after a scan came back with items — a failed or empty
    /// scan never spends one of the user's free scans.
    static func recordSuccessfulScan(
        on date: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) {
        let key = weekKey(for: date, calendar: calendar)
        defaults.set(defaults.integer(forKey: key) + 1, forKey: key)
    }

    /// The proxy said this install has no free scans left this week —
    /// typically after a reinstall emptied UserDefaults. Brings the local
    /// count up to the allowance so the caption agrees; never lowers it.
    static func recordAllowanceExhausted(
        on date: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) {
        let key = weekKey(for: date, calendar: calendar)
        defaults.set(max(defaults.integer(forKey: key), freeScansPerWeek), forKey: key)
    }

    // MARK: - Proxy headers

    enum Header {
        static let metered = "X-Atlas-Scan-Metered"
        static let installID = "X-Atlas-Install-Id"
        static let week = "X-Atlas-Scan-Week"
        static let entitlement = "X-Atlas-Entitlement"
    }

    /// Headers on a scan that spends the allowance. The proxy counts it
    /// against `installID` unless `entitlementJWS` — the StoreKit signed
    /// transaction of a Pro entitlement — verifies. Empty while the
    /// paywall is off: the app then treats everyone as unlimited, so the
    /// proxy must not count (and refuse) a fourth scan in the week.
    static func serverHeaders(
        installID: String, weekID: String, entitlementJWS: String?, paywallEnabled: Bool
    ) -> [String: String] {
        guard paywallEnabled else { return [:] }
        var headers = [Header.metered: "1", Header.installID: installID, Header.week: weekID]
        if let entitlementJWS, !entitlementJWS.isEmpty {
            headers[Header.entitlement] = entitlementJWS
        }
        return headers
    }

    /// True when a 429 body is the proxy's free-allowance refusal
    /// (`{"error":{"code":"scan_quota"}}`) rather than a rate limit.
    static func isAllowanceRefusal(_ body: Data) -> Bool {
        struct Envelope: Decodable {
            struct Failure: Decodable { let code: String? }
            let error: Failure?
        }
        return (try? JSONDecoder().decode(Envelope.self, from: body))?.error?.code == "scan_quota"
    }
}
