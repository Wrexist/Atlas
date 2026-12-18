import CryptoKit
import Foundation

/// Coordinates the AI weekly summary lifecycle. Owns the network
/// call to the Vercel proxy, the on-disk cache (one entry per
/// week on `UserProfile.weeklySummaries`, persisted device-only by
/// `WeeklySummaryLocalStore`), the Pro gate, the
/// opt-out check, and the deterministic offline fallback.
///
/// Gating order on `generate(...)`:
///   1. `enabled` (Pro user + profile opt-in) → else throw
///      `.disabled`
///   2. Cached summary for this week exists? → return it
///   3. Engine produces a non-nil aggregate? → else throw
///      `.insufficientData`
///   4. Proxy call succeeds → return AI summary
///   5. Proxy call fails → return deterministic offline summary
///      (still cached so repeated taps don't re-fire the call)
@MainActor
final class WeeklySummaryService {
    static let shared = WeeklySummaryService()

    private let session: URLSession
    private let endpointOverride: URL?
    private let secretOverride: String?
    /// The recap uploads weekly totals and the HRV trend, so it honours
    /// the same AI data-sharing consent the Privacy screen revokes.
    private let isConsentGranted: () -> Bool
    /// "Your body this week" goes to the proxy only under the Biology
    /// summary consent, which already covers sending these readings.
    private let isBodyConsentGranted: () -> Bool
    /// The week's weight change was first disclosed by the v5 Biology
    /// summary consent, so an older grant that still covers the body
    /// facts does not cover it.
    private let isWeightConsentGranted: () -> Bool

    /// Maximum cached weekly summaries before older ones are
    /// trimmed. 26 weeks × ~500 bytes per summary = ~13 KB JSON,
    /// well within the comfortable bound for the profile sidecar.
    static let maxCachedSummaries: Int = 26

    init(
        session: URLSession = .shared,
        endpointOverride: URL? = nil,
        secretOverride: String? = nil,
        isConsentGranted: @escaping () -> Bool = { AIDataConsent.isGranted },
        isBodyConsentGranted: @escaping () -> Bool = { AIDataConsent.isWeeklyBodyFactsGranted },
        isWeightConsentGranted: @escaping () -> Bool = { AIDataConsent.isBiologySummaryGranted }
    ) {
        self.session = session
        self.endpointOverride = endpointOverride
        self.secretOverride = secretOverride
        self.isConsentGranted = isConsentGranted
        self.isBodyConsentGranted = isBodyConsentGranted
        self.isWeightConsentGranted = isWeightConsentGranted
    }

    // MARK: - Gates

    /// True when the feature is allowed to run for this user.
    /// Pro check + per-user opt-out toggle. View layer reads this
    /// to decide whether to render the summary card at all.
    func isAvailable(profile: UserProfile) -> Bool {
        guard StoreService.shared.canAccessAIFeatures else { return false }
        return profile.weeklySummaryEnabled
    }

    // MARK: - Generation

    enum GenerationError: Error {
        /// User isn't Pro or has the toggle off — caller suppresses
        /// the card entirely.
        case disabled
        /// `WeeklySummaryEngine.build(...)` returned nil. Fewer
        /// than 3 days with any logged activity in the window. Caller suppresses
        /// the card.
        case insufficientData
        case proxyNotConfigured
        /// Throttled or over the daily quota at the proxy. Distinguished
        /// from a generic failure so the caller can retry later rather
        /// than treat it as a permanent error — the recap is weekly, so
        /// tomorrow is always soon enough.
        case rateLimited
        case requestFailed(String)
    }

    /// Generates the summary for the current week. Pure with
    /// respect to `profile` — never mutates it. Caller writes the
    /// returned summary back via `record(_:in:)` once the await
    /// resolves; splitting read + write avoids passing inout
    /// across an await point, which Swift 6's exclusivity check
    /// rightly complains about for reference-rooted lvalues.
    func generate(
        profile: UserProfile,
        protocols: [PeptideProtocol],
        entries: [ProtocolEntry],
        workoutDates: [Date] = [],
        hrvSeries: [(date: Date, value: Double)] = [],
        topInsightCategory: String? = nil,
        bodyFacts: [WeeklyBodyEngine.Fact] = [],
        behavior: WeeklyBehaviorEngine.Facts? = nil,
        referenceDate: Date = Date(),
        forceRefresh: Bool = false
    ) async throws -> WeeklySummary {
        guard isAvailable(profile: profile) else {
            throw GenerationError.disabled
        }

        guard var aggregate = WeeklySummaryEngine.build(
            profile: profile,
            protocols: protocols,
            entries: entries,
            workoutDates: workoutDates,
            referenceDate: referenceDate,
            hrvSeries: hrvSeries,
            topInsightCategory: topInsightCategory
        ) else {
            throw GenerationError.insufficientData
        }
        if !bodyFacts.isEmpty, isBodyConsentGranted() {
            aggregate.body = bodyFacts
        }
        aggregate.behavior = behavior.flatMap { Self.consented($0, weightConsent: isWeightConsentGranted()) }

        // Cache hit — return without re-firing the API call unless the
        // caller explicitly asked for a refresh. A cache must never
        // outlive its source data: the hit is honoured only when the
        // stored fingerprint still matches what the week's entries,
        // meals, check-ins and labs produce today. A mismatch (dose
        // un-logged, meal deleted, lab added) regenerates.
        if !forceRefresh,
           let cached = profile.weeklySummaries[aggregate.weekStart],
           Self.isFresh(cached, for: aggregate, now: Date()) {
            return cached
        }

        return await fetchOrFallback(aggregate: aggregate, bodyFacts: bodyFacts)
    }

    /// Inserts the summary into the profile's cache and trims to
    /// `maxCachedSummaries`. Sync, so calling sites can hop on the
    /// main actor and write without crossing an await — Swift 6
    /// exclusivity friendly.
    func record(_ summary: WeeklySummary, in profile: inout UserProfile) {
        write(summary: summary, into: &profile)
    }

    /// Retrieves a cached summary if one exists for the week
    /// containing `date`. Read-only — does not mutate the profile
    /// and does not trigger a fetch. Used by archive views.
    func cached(in profile: UserProfile, for date: Date) -> WeeklySummary? {
        let weekStart = Self.weekStartString(for: date)
        return profile.weeklySummaries[weekStart]
    }

    /// Like `cached(in:for:)`, but only returns a summary whose source
    /// fingerprint still matches the current week's data — the
    /// synchronous fast path Home uses before falling back to
    /// `generate(...)`. Returns nil (a miss) when the source data has
    /// changed since generation, when the cached entry predates
    /// fingerprinting, or when the week no longer has enough data to
    /// build an aggregate at all.
    func cachedIfFresh(
        profile: UserProfile,
        protocols: [PeptideProtocol],
        entries: [ProtocolEntry],
        workoutDates: [Date] = [],
        referenceDate: Date = Date()
    ) -> WeeklySummary? {
        guard let aggregate = WeeklySummaryEngine.build(
            profile: profile,
            protocols: protocols,
            entries: entries,
            workoutDates: workoutDates,
            referenceDate: referenceDate
        ) else { return nil }
        guard let cached = profile.weeklySummaries[aggregate.weekStart],
              Self.isFresh(cached, for: aggregate, now: Date())
        else { return nil }
        return cached
    }

    /// How long a stale summary (its source data changed) stays on Today
    /// before it is regenerated. A weekly recap doesn't need a new AI
    /// request for every dose, meal or check-in logged that day.
    static let staleRegenerationInterval: TimeInterval = 6 * 60 * 60

    /// True when a stale summary is old enough to regenerate. An offline
    /// fallback retries the proxy sooner, on `offlineRetryInterval`.
    static func isDueForRegeneration(_ summary: WeeklySummary, now: Date = Date()) -> Bool {
        let interval = summary.kind == .offline ? offlineRetryInterval : staleRegenerationInterval
        return now.timeIntervalSince(summary.generatedAt) >= interval
    }

    /// How long an offline fallback is served before the next load
    /// retries the proxy. Without it one network blip or 429 pinned
    /// the template text until the user edited data or tapped refresh.
    static let offlineRetryInterval: TimeInterval = 60 * 60

    /// A cached summary is served only while its source data is
    /// unchanged and, for an offline fallback, for `offlineRetryInterval`.
    static func isFresh(_ cached: WeeklySummary, for aggregate: WeeklyAggregate, now: Date) -> Bool {
        guard cached.sourceFingerprint == sourceFingerprint(of: aggregate) else { return false }
        return cached.kind == .ai || now.timeIntervalSince(cached.generatedAt) < offlineRetryInterval
    }

    /// Deterministic hash of the user-editable inputs of an aggregate.
    /// Deliberately excludes `biometrics` and `body` (HealthKit series arrive
    /// passively and would re-fire the API on every new sample),
    /// `behavior` (read from on-device stores the cache check doesn't load;
    /// the recap catches up at its next regeneration) and
    /// `topInsightCategory` (derived, churny) — the finding this guards
    /// against is edits to entries, workouts, meals, check-ins and labs.
    /// The locale's language is included because the proxy writes the
    /// summary in the app's language, so switching language must
    /// regenerate it. The region is left out: moving from en_US to en_SE
    /// changes no word of the summary and should not cost a proxy call.
    static func sourceFingerprint(
        of aggregate: WeeklyAggregate,
        locale: String = MealScannerService.localeIdentifier
    ) -> String {
        struct Sources: Encodable {
            let language: String
            let weekStart: String
            let compliance: WeeklyAggregate.Compliance
            let streak: WeeklyAggregate.Streak
            let outcomes: WeeklyAggregate.Outcomes?
            let nutrition: WeeklyAggregate.Nutrition?
            let training: WeeklyAggregate.Training?
            let labs: WeeklyAggregate.Labs
        }
        let sources = Sources(
            language: String(locale.split(separator: "_").first ?? ""),
            weekStart: aggregate.weekStart,
            compliance: aggregate.compliance,
            streak: aggregate.streak,
            outcomes: aggregate.outcomes,
            nutrition: aggregate.nutrition,
            training: aggregate.training,
            labs: aggregate.labs
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(sources) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Weight is a body metric, which the recap sends only under the
    /// Biology summary consent that disclosed it. Nil when nothing is
    /// left to send.
    static func consented(_ behavior: WeeklyBehaviorEngine.Facts, weightConsent: Bool) -> WeeklyBehaviorEngine.Facts? {
        var behavior = behavior
        if !weightConsent { behavior.weightChangeKg = nil }
        return behavior.isEmpty ? nil : behavior
    }

    // MARK: - Network

    /// Calls the proxy, falls back to a deterministic offline
    /// summary when the network is unreachable. Both branches
    /// produce a `WeeklySummary` with the same shape so the UI
    /// renders identically; only the `kind` field distinguishes.
    /// Without AI data-sharing consent nothing is sent; the offline
    /// recap is built on device instead. `bodyFacts` are kept on the
    /// summary either way, so the section shows even when the proxy
    /// ignores them. Internal for tests.
    func fetchOrFallback(aggregate: WeeklyAggregate, bodyFacts: [WeeklyBodyEngine.Fact] = []) async -> WeeklySummary {
        let fingerprint = Self.sourceFingerprint(of: aggregate)
        guard isConsentGranted() else {
            return offlineSummary(for: aggregate, fingerprint: fingerprint, bodyFacts: bodyFacts)
        }
        do {
            let text = try await fetchAISummary(aggregate: aggregate)
            return WeeklySummary(
                weekStart: aggregate.weekStart,
                text: text,
                keyStats: keyStats(from: aggregate),
                kind: .ai,
                generatedAt: Date(),
                sourceFingerprint: fingerprint,
                bodyFacts: bodyFacts.isEmpty ? nil : bodyFacts
            )
        } catch {
            // `.private` — `String(describing:)` on a URLError /
            // DecodingError can carry the proxy endpoint URL and
            // response-body fragments, which shouldn't land in
            // Console.app / sysdiagnose at `.public`.
            AppLog.persistence.error(
                "Weekly summary fetch failed: \(String(describing: error), privacy: .private)"
            )
            return offlineSummary(for: aggregate, fingerprint: fingerprint, bodyFacts: bodyFacts)
        }
    }

    private func offlineSummary(
        for aggregate: WeeklyAggregate,
        fingerprint: String,
        bodyFacts: [WeeklyBodyEngine.Fact]
    ) -> WeeklySummary {
        WeeklySummary(
            weekStart: aggregate.weekStart,
            text: OfflineWeeklySummaryFormatter.summary(from: aggregate),
            keyStats: keyStats(from: aggregate),
            kind: .offline,
            generatedAt: Date(),
            sourceFingerprint: fingerprint,
            bodyFacts: bodyFacts.isEmpty ? nil : bodyFacts
        )
    }

    private func fetchAISummary(aggregate: WeeklyAggregate) async throws -> String {
        guard let endpoint = endpoint else {
            throw GenerationError.proxyNotConfigured
        }
        guard let secret = proxySecret, !secret.isEmpty else {
            throw GenerationError.proxyNotConfigured
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(secret, forHTTPHeaderField: "X-Peptide-Proxy")
        // The proxy writes the recap in this language; the app's UI
        // language can differ from the phone's.
        if let language = Bundle.main.preferredLocalizations.first {
            request.setValue(language, forHTTPHeaderField: "Accept-Language")
        }
        // The proxy refuses this route without a verified Pro entitlement;
        // a refusal lands on the offline recap like any other failure.
        if let entitlementJWS = await StoreService.shared.resolvedProEntitlementJWS() {
            request.setValue(entitlementJWS, forHTTPHeaderField: MealScanQuota.Header.entitlement)
        }
        request.httpBody = try JSONEncoder().encode(RequestEnvelope(
            aggregate: aggregate,
            locale: MealScannerService.localeIdentifier
        ))

        var (data, response) = try await session.data(for: attested(request))
        if let http = response as? HTTPURLResponse, http.statusCode == 401,
           await AppAttestService.shared.recover(
               fromRejection: data, serverDate: http.value(forHTTPHeaderField: "Date")
           ) {
            // The proxy lost this install's key or refused the device
            // clock: recover and send once more rather than stay on the
            // offline recap.
            (data, response) = try await session.data(for: attested(request, waitForRegistration: true))
        }
        guard let http = response as? HTTPURLResponse else {
            throw GenerationError.requestFailed("Invalid response")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 429 {
                throw GenerationError.rateLimited
            }
            throw GenerationError.requestFailed("HTTP \(http.statusCode)")
        }

        let decoded = try JSONDecoder().decode(ResponseEnvelope.self, from: data)
        let trimmed = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GenerationError.requestFailed("Empty text")
        }
        return trimmed
    }

    /// `request` with a fresh App Attest assertion — see
    /// AppAttestService; absence falls back to secret-only auth.
    private func attested(_ request: URLRequest, waitForRegistration: Bool = false) async -> URLRequest {
        var request = request
        if let attestHeaders = await AppAttestService.shared.assertionHeaders(waitForRegistration: waitForRegistration) {
            for (field, value) in attestHeaders {
                request.setValue(value, forHTTPHeaderField: field)
            }
        }
        return request
    }

    // MARK: - Cache write

    /// Inserts the summary keyed by `weekStart`, then trims to
    /// the `maxCachedSummaries` newest entries so the JSON stays
    /// small under long-running use.
    private func write(summary: WeeklySummary, into profile: inout UserProfile) {
        profile.weeklySummaries[summary.weekStart] = summary
        if profile.weeklySummaries.count > Self.maxCachedSummaries {
            let sorted = profile.weeklySummaries.keys.sorted(by: >)
            let keep = Set(sorted.prefix(Self.maxCachedSummaries))
            profile.weeklySummaries = profile.weeklySummaries.filter { keep.contains($0.key) }
        }
    }

    // MARK: - Helpers

    /// Builds the cache key "yyyy-MM-dd" anchored to the user's local
    /// calendar's week-start. Previously ISO8601DateFormatter had no
    /// timezone set and defaulted to UTC, while the week-range
    /// computation ran in user-local TZ — for users east of UTC
    /// (AEDT, JST) the key wrote the previous Sunday's date and
    /// cache lookups missed (audit Biology H8). Now stamps with the
    /// calendar's timezone so the key round-trips locally.
    nonisolated static func weekStartString(for date: Date) -> String {
        var calendar = Calendar(identifier: .iso8601)
        calendar.firstWeekday = 2
        // Fall back to the date itself (not `DateInterval()`, whose
        // start is `.distantPast` — that produced a `0001-01-01` key
        // that never matched any real lookup, re-firing the API).
        let interval = calendar.dateInterval(of: .weekOfYear, for: date)
            ?? DateInterval(start: date, duration: 0)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = calendar.timeZone
        return formatter.string(from: interval.start)
    }

    private func keyStats(from aggregate: WeeklyAggregate) -> WeeklySummary.KeyStats {
        let composite = aggregate.outcomes.map {
            ($0.energyAvg + $0.sleepAvg + $0.recoveryAvg + $0.moodAvg + $0.focusAvg) / 5.0
        }
        return WeeklySummary.KeyStats(
            compliancePct: aggregate.compliance.pct,
            dosesCompleted: aggregate.compliance.completed,
            dosesTotal: aggregate.compliance.total,
            currentStreak: aggregate.streak.current,
            avgCheckInScore: composite,
            avgCalories: aggregate.nutrition?.avgCalories,
            hrvDelta: aggregate.biometrics?.hrvDelta
        )
    }

    private var endpoint: URL? {
        endpointOverride ?? MealScannerService.urlSetting(forKey: "WEEKLY_SUMMARY_ENDPOINT")
    }

    private var proxySecret: String? {
        secretOverride ?? MealScannerService.stringSetting(forKey: "WEEKLY_SUMMARY_SECRET")
    }

    // MARK: - Wire formats

    /// `locale` tells the proxy which language to write in: the aggregate
    /// is numbers only, so the model has no text to mirror.
    private struct RequestEnvelope: Encodable {
        let aggregate: WeeklyAggregate
        let locale: String
    }

    private struct ResponseEnvelope: Decodable {
        let text: String
        let generatedAt: String?
    }
}
