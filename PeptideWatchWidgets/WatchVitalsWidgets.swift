import SwiftUI
import WidgetKit

// MARK: - Provider

struct WatchVitalsEntry: TimelineEntry {
    let date: Date
    /// False until the phone has written `watch_data.json`: no vitals yet
    /// means "not synced", not "no Health data".
    var synced = true
    let vitals: WatchVitalsSnapshot?
    var healthConnected = false

    /// Up the Smart Stack in the hours after waking, when last night's
    /// sleep and the day's recovery are what the wrist is raised for.
    var relevance: TimelineEntryRelevance? {
        WidgetRelevanceEngine.morning(sleepEnd: vitals?.sleep?.end, at: date).timelineRelevance
    }

    static let placeholder = WatchVitalsEntry(
        date: .now,
        vitals: WatchVitalsSnapshot(
            recoveryScore: 82,
            restingHeartRate: 56,
            restingHeartRateBaseline: 58,
            hrv: 64,
            hrvBaseline: 59,
            sleep: WatchSleepSnapshot(
                score: 84,
                start: .now.addingTimeInterval(-8 * 3600),
                end: .now.addingTimeInterval(-30 * 60),
                deepMinutes: 72,
                coreMinutes: 236,
                remMinutes: 104,
                unspecifiedMinutes: 0,
                awakeMinutes: 18
            ),
            measuredAt: .now
        )
    )
}

/// Reads the vitals the Watch app mirrors into `watch_data.json`. The
/// phone recomputes them on each app activation, so an hourly refresh
/// is plenty to pick up a new snapshot.
struct WatchVitalsProvider: TimelineProvider {
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func placeholder(in context: Context) -> WatchVitalsEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WatchVitalsEntry) -> Void) {
        completion(context.isPreview ? .placeholder : entry(readWatchData(), at: .now))
    }

    /// A second entry at midnight retires yesterday's score and last
    /// night's sleep on time, even when the hourly reload runs late.
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchVitalsEntry>) -> Void) {
        let now = Date.now
        let calendar = Calendar.current
        let watchData = readWatchData()
        let midnight = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        let next = calendar.date(byAdding: .hour, value: 1, to: now) ?? now
        completion(Timeline(
            entries: [entry(watchData, at: now), entry(watchData, at: midnight)],
            policy: .after(min(next, midnight))
        ))
    }

    private func readWatchData() -> WatchData? {
        guard let url = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
                .appendingPathComponent("watch_data.json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? Self.decoder.decode(WatchData.self, from: data)
    }

    private func entry(_ watchData: WatchData?, at date: Date) -> WatchVitalsEntry {
        guard let shown = watchData?.forDisplay(at: date) else {
            return WatchVitalsEntry(date: date, synced: false, vitals: nil)
        }
        return WatchVitalsEntry(date: date, vitals: shown.vitals, healthConnected: shown.healthConnected ?? false)
    }
}

// MARK: - Recovery

struct WatchRecoveryEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchVitalsEntry

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryInline: inline
        default: rectangular
        }
    }

    private var vitals: WatchVitalsSnapshot? { entry.vitals }

    /// The score while it is still today's. One measured days ago reads
    /// as unknown rather than as this morning's recovery.
    private var score: Int? {
        vitals.flatMap { $0.isStale(at: entry.date) ? nil : $0.recoveryScore }
    }

    private var circular: some View {
        Gauge(value: Double(score ?? 0), in: 0...100) {
            Image(systemName: "heart.fill")
        } currentValueLabel: {
            Text(score.map(WatchFormat.recovery) ?? "—")
                .widgetAccentable()
        }
        .gaugeStyle(.accessoryCircular)
        .tint(WatchPalette.heart)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            score.map { Text("Recovery score \($0)") } ?? Text("Recovery score unavailable")
        )
        .containerBackground(for: .widget) { Color.clear }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Recovery", systemImage: "heart.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WatchPalette.heart)
            if let vitals {
                Text(score.map(WatchFormat.recovery) ?? "—")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .widgetAccentable()
                Text(vitals.isStale(at: entry.date)
                     ? String(localized: "Updated \(vitals.measuredAt.formatted(.relative(presentation: .named)))")
                     : detail(vitals))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(!entry.synced
                     ? String(localized: "Open Atlas on iPhone")
                     : entry.healthConnected
                     ? String(localized: "No recovery data yet")
                     : String(localized: "Connect Apple Health in Atlas"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }

    private var inline: some View {
        Label(
            score.map { String(localized: "Recovery \(WatchFormat.recovery($0))") } ?? String(localized: "Recovery —"),
            systemImage: "heart.fill"
        )
        .containerBackground(for: .widget) { Color.clear }
    }

    private func detail(_ vitals: WatchVitalsSnapshot) -> String {
        [
            vitals.restingHeartRate.map { String(localized: "\($0) bpm") },
            vitals.hrv.map { String(localized: "HRV \($0) ms") },
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}

struct WatchRecoveryWidget: Widget {
    let kind = "WatchRecoveryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchVitalsProvider()) { entry in
            WatchRecoveryEntryView(entry: entry)
                .widgetURL(WatchPage.recovery.url)
        }
        .configurationDisplayName("Recovery")
        .description("Your Recovery score, resting heart rate and HRV.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Sleep

struct WatchSleepEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchVitalsEntry

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryInline: inline
        default: rectangular
        }
    }

    private var sleep: WatchSleepSnapshot? { entry.vitals?.sleep }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let sleep {
                SleepStageRing(slices: sleep.slices, lineWidth: 5)
                    .padding(2)
                Text("\(sleep.score)")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .widgetAccentable()
            } else {
                Image(systemName: "bed.double.fill")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sleep.map { String(localized: "Sleep score \($0.score), \($0.band.label)") }
                            ?? emptyMessage)
        .containerBackground(for: .widget) { Color.clear }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Sleep score", systemImage: "bed.double.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WatchPalette.sleepAccent)
            if let sleep {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(sleep.score)")
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .widgetAccentable()
                    Text(sleep.band.label)
                        .font(.caption.weight(.semibold))
                }
                Text("\(WatchFormat.duration(minutes: sleep.asleepMinutes)) asleep")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(emptyMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }

    /// Matches Recovery: not synced, not connected, vitals from an earlier
    /// day (last night isn't loaded yet, not missing), or connected with
    /// no night recorded.
    private var emptyMessage: String {
        !entry.synced ? String(localized: "Open Atlas on iPhone")
            : !entry.healthConnected ? String(localized: "Connect Apple Health in Atlas")
            : entry.vitals?.isStale(at: entry.date) == true ? String(localized: "Open Atlas on iPhone to load last night")
            : String(localized: "No sleep recorded last night")
    }

    private var inline: some View {
        Label(
            sleep.map { String(localized: "Sleep \($0.score) · \(WatchFormat.duration(minutes: $0.asleepMinutes))") }
                ?? String(localized: "Sleep —"),
            systemImage: "bed.double.fill"
        )
        .containerBackground(for: .widget) { Color.clear }
    }
}

struct WatchSleepWidget: Widget {
    let kind = "WatchSleepWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchVitalsProvider()) { entry in
            WatchSleepEntryView(entry: entry)
                .widgetURL(WatchPage.sleep.url)
        }
        .configurationDisplayName("Sleep score")
        .description("Last night's sleep score and time asleep.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}
