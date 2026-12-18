import Foundation

/// Anonymized aggregate the iOS app posts to the AI weekly-summary
/// endpoint. Designed to carry enough signal for the model to write
/// a meaningful 150-word recap, *without* exposing peptide names,
/// raw entry timestamps, UUIDs, or any other identifying data.
///
/// Privacy contract:
///   • No `peptide.name`, `peptide.abbreviation`, or protocol names
///   • No per-entry dates beyond `weekStart`
///   • No body metrics (weight, photos, height), except the week's
///     weight change (`behavior`) under the Biology summary consent
///   • No raw lab values — only "did the user log any this week"
///   • No free-text fields (notes, journal entries)
///   • Apple Health beyond the HRV trend (`body`) only with the
///     Biology summary consent, and only as compared-to-usual facts
///
/// The proxy logs aggregate counts only; nothing crosses the
/// network that could be used to reconstruct the user's protocol.
struct WeeklyAggregate: Codable, Hashable, Sendable {
    /// ISO-8601 date of the Monday that starts the week. Mondays
    /// (not Sundays) so US + Europe agree on the week boundary
    /// — the model needs a stable cadence, not a locale-correct
    /// week-start.
    let weekStart: String

    let compliance: Compliance
    let streak: Streak
    let outcomes: Outcomes?
    let nutrition: Nutrition?
    let biometrics: Biometrics?
    let training: Training?
    let labs: Labs
    /// Stable category for the highest-priority observation the
    /// on-device InsightEngine surfaced for the week. Used to be a
    /// free-text title string (e.g. "Evening doses need attention")
    /// which violated the aggregate's privacy contract by leaking
    /// dose-timing patterns into a server-bound payload. The model
    /// can re-phrase from the category code + the numeric fields
    /// already present in the aggregate.
    let topInsightCategory: String?
    /// "Your body this week" facts from `WeeklyBodyEngine`. Set only when
    /// the user allowed the Biology summary to be shared, which already
    /// covers these Apple Health readings; nil otherwise, and the facts
    /// stay on device.
    var body: [WeeklyBodyEngine.Fact]? = nil
    /// "Is it working?": day scores, habits, the week's plan, weight
    /// change and the top lift, from `WeeklyBehaviorEngine`. Numbers and
    /// fixed codes only; nil when none has data. The weight change is
    /// kept only under the Biology summary consent.
    var behavior: WeeklyBehaviorEngine.Facts? = nil

    struct Compliance: Codable, Hashable, Sendable {
        let completed: Int
        let total: Int
        let pct: Double
        /// Best individual day's compliance fraction this week
        /// (0…1). Used by the model to call out "your strongest
        /// day was…" without needing the raw date.
        let bestDayPct: Double
        /// Number of distinct days with at least one logged dose.
        /// Lets the model distinguish "every day, light volume"
        /// from "three days, heavy volume" at the same total.
        let activeDaysCount: Int
    }

    struct Streak: Codable, Hashable, Sendable {
        let current: Int
        let best: Int
    }

    /// 5-dimension outcome check-in averages + change vs. the prior
    /// week. Nil when the user logged fewer than 3 check-ins —
    /// averages over 1-2 days are noise, not signal.
    struct Outcomes: Codable, Hashable, Sendable {
        let energyAvg: Double
        let sleepAvg: Double
        let recoveryAvg: Double
        let moodAvg: Double
        let focusAvg: Double
        /// Composite (mean of all 5) week-over-week delta. Positive
        /// = improving; negative = declining.
        let compositeDelta: Double
        let checkInsCount: Int
    }

    /// Nutrition aggregates. Nil when the user has no calorie
    /// target set OR logged fewer than 2 days of meals — the
    /// summary skips this whole section in that case.
    struct Nutrition: Codable, Hashable, Sendable {
        let avgCalories: Int
        let targetCalories: Int
        let mealLoggingDays: Int
        let proteinAvgG: Int
        let proteinTargetG: Int
        /// Days left out of the averages: paused or marked incomplete
        /// (`UncountedDaysEngine`). Nil when none, and in recaps saved
        /// before the field existed.
        var uncountedDays: Int? = nil
    }

    /// HealthKit-derived aggregates. Nil when the user hasn't
    /// connected Apple Health or the period has no HK data.
    struct Biometrics: Codable, Hashable, Sendable {
        let hrvAvg: Int?
        let hrvDelta: Int?
    }

    /// Nil when no training session started this week.
    struct Training: Codable, Hashable, Sendable {
        /// Distinct days with at least one training session.
        let sessionDays: Int
    }

    struct Labs: Codable, Hashable, Sendable {
        /// Distinct panels with a new entry this week. Zero when
        /// the user didn't log anything; the model is instructed
        /// not to mention labs in that case.
        let newPanelsLogged: Int
    }
}

/// The completed summary returned by the server. `text` is the
/// AI-generated paragraph; `keyStats` mirror what was sent in the
/// aggregate so the card can render a stats grid without rebuilding
/// the math client-side.
///
/// `kind` distinguishes a real AI response from a deterministic
/// offline fallback the iOS client builds when the server is
/// unreachable — UI surfaces a "Offline summary" chip in that case
/// so the user knows the text didn't go through the AI.
struct WeeklySummary: Codable, Hashable, Sendable, Identifiable {
    /// `weekStart` ISO date doubles as the identifier. One summary
    /// per week.
    var id: String { weekStart }
    let weekStart: String
    let text: String
    let keyStats: KeyStats
    let kind: Kind
    let generatedAt: Date
    /// Hash of the user-editable source data (compliance, streak,
    /// outcomes, nutrition, training, labs) the summary was generated from.
    /// `WeeklySummaryService` treats a mismatch as a cache miss so an
    /// edit within the week (a dose un-logged, a meal deleted) can't be
    /// served a frozen summary. Optional: summaries cached before this
    /// field existed decode as nil and are treated as stale once.
    var sourceFingerprint: String? = nil
    /// "Your body this week", computed on device when the summary was
    /// generated and shown under the recap whatever the server wrote.
    /// Nil for summaries without Apple Health data or cached before it.
    var bodyFacts: [WeeklyBodyEngine.Fact]? = nil

    enum Kind: String, Codable, Hashable, Sendable {
        /// Sent through the AI proxy and rendered from the model.
        case ai
        /// Server unreachable or user opted out — text was built
        /// on-device from the aggregate using a deterministic
        /// template.
        case offline
    }

    struct KeyStats: Codable, Hashable, Sendable {
        let compliancePct: Double
        let dosesCompleted: Int
        let dosesTotal: Int
        let currentStreak: Int
        let avgCheckInScore: Double?
        let avgCalories: Int?
        let hrvDelta: Int?
    }
}

extension WeeklySummary {
    /// Empty stand-in for a binding's `get` fallback when a summary
    /// disappears between push and render; SwiftUI needs a non-nil
    /// value out of the closure even though it is never shown.
    static func placeholder(weekStart: String) -> WeeklySummary {
        WeeklySummary(
            weekStart: weekStart,
            text: "",
            keyStats: .init(
                compliancePct: 0,
                dosesCompleted: 0,
                dosesTotal: 0,
                currentStreak: 0,
                avgCheckInScore: nil,
                avgCalories: nil,
                hrvDelta: nil
            ),
            kind: .offline,
            generatedAt: Date()
        )
    }
}

extension WeeklySummary {
    /// The recap text cut to whole sentences within `limit` characters,
    /// for a card preview. Sentence breaking (not the last ".") keeps a
    /// decimal like "4.1" intact and keeps the sentence's own period;
    /// "…" marks only text that was actually removed.
    static func preview(of text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        var end = text.startIndex
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .substringNotRequired]) { _, range, _, stop in
            guard text.distance(from: text.startIndex, to: range.upperBound) <= limit else {
                stop = true
                return
            }
            end = range.upperBound
        }
        if end > text.startIndex {
            return text[..<end].trimmingCharacters(in: .whitespacesAndNewlines) + " …"
        }
        // The first sentence alone is too long: cut at a word instead.
        let prefix = text.prefix(limit)
        let cut = prefix.lastIndex(where: \.isWhitespace) ?? prefix.endIndex
        return prefix[..<cut].trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// Spoken form of the week-over-week HRV delta, shared by the Today
    /// card and the detail view so VoiceOver never reads "delta, m s".
    static func hrvChangeAccessibilityLabel(_ delta: Int) -> String {
        let ms = abs(delta)
        if delta > 0 { return String(localized: "HRV change, up \(ms) milliseconds versus prior week") }
        if delta < 0 { return String(localized: "HRV change, down \(ms) milliseconds versus prior week") }
        return String(localized: "HRV change, no change versus prior week")
    }
}

extension WeeklySummary {
    /// Parses in the local zone, matching how `WeeklySummaryService`
    /// writes the key; the GMT default put US users a day early.
    @MainActor private static let weekStartParser: ISO8601DateFormatter = {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withFullDate]
        parser.timeZone = .current
        return parser
    }()

    /// "Week of Oct 19" for an ISO yyyy-MM-dd `weekStart`, shared by the
    /// Today card and the detail view so both show the same title. Nil
    /// when the key doesn't parse, leaving the fallback to the caller.
    @MainActor static func weekTitle(for isoWeekStart: String) -> String? {
        guard let date = weekStartParser.date(from: isoWeekStart) else { return nil }
        return String(localized: "Week of \(date.formatted(.dateTime.month(.abbreviated).day()))")
    }
}
