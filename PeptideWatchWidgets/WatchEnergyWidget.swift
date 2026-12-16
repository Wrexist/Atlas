import SwiftUI
import WidgetKit

// MARK: - Provider

struct WatchEnergyEntry: TimelineEntry {
    let date: Date
    /// Energy at `date` along the phone's curve; nil before the phone has
    /// worked it out today, or once the curve has run past bedtime.
    let value: Int?
    /// When the phone last measured it, so a reading stepped along the
    /// curve for hours can say it is an estimate.
    let updated: Date?
    /// Expected energy at bedtime.
    let bedtime: EnergyWidgetSnapshot.Point?

    static let placeholder = WatchEnergyEntry(
        date: .now,
        value: 64,
        updated: .now,
        bedtime: .init(date: .now.addingTimeInterval(9 * 3600), value: 31)
    )

    /// The reading counts as measured for this long after the phone's
    /// update; after it the complication marks it as an estimate.
    static let measuredFor: TimeInterval = 90 * 60

    var isEstimate: Bool {
        guard let updated else { return false }
        return date.timeIntervalSince(updated) > Self.measuredFor
    }
}

/// Steps along the energy curve the phone sends with `watch_data.json`,
/// a quarter hour at a time, so the face drains through the day without
/// the phone. A new push reloads the timeline.
struct WatchEnergyProvider: TimelineProvider {
    static let step: TimeInterval = 15 * 60

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func placeholder(in context: Context) -> WatchEnergyEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WatchEnergyEntry) -> Void) {
        completion(context.isPreview ? .placeholder : Self.entries(readEnergy(), at: .now)[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEnergyEntry>) -> Void) {
        let now = Date.now
        let entries = Self.entries(readEnergy(), at: now)
        // Past the curve's end nothing changes until the phone pushes again;
        // an hourly look catches a push that missed its reload.
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: now) ?? now
        completion(Timeline(entries: entries, policy: .after(max(next, entries.last?.date ?? now))))
    }

    /// One entry each quarter hour from now to bedtime, then an empty one.
    static func entries(_ snapshot: EnergyWidgetSnapshot?, at now: Date) -> [WatchEnergyEntry] {
        guard let snapshot else {
            return [WatchEnergyEntry(date: now, value: nil, updated: nil, bedtime: nil)]
        }
        let bedtime = snapshot.ahead.last
        let end = bedtime?.date ?? snapshot.updated.addingTimeInterval(EnergyWidgetSnapshot.staleAfter)
        var entries: [WatchEnergyEntry] = []
        var date = now
        while date <= end, entries.count < 96 {
            entries.append(WatchEnergyEntry(date: date, value: snapshot.value(at: date), updated: snapshot.updated, bedtime: bedtime))
            date = date.addingTimeInterval(step)
        }
        entries.append(WatchEnergyEntry(date: max(now, end.addingTimeInterval(1)), value: nil, updated: snapshot.updated, bedtime: nil))
        return entries
    }

    private func readEnergy() -> EnergyWidgetSnapshot? {
        guard let url = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
                .appendingPathComponent("watch_data.json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return (try? Self.decoder.decode(WatchData.self, from: data))?.energy
    }
}

// MARK: - View

struct WatchEnergyEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchEnergyEntry

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryInline: inline
        default: rectangular
        }
    }

    private var valueText: String {
        guard let value = entry.value else { return "—" }
        return entry.isEstimate ? "~\(value)" : "\(value)"
    }

    private var circular: some View {
        Gauge(value: Double(entry.value ?? 0), in: 0...100) {
            Image(systemName: "bolt.fill")
        } currentValueLabel: {
            Text(valueText)
                .widgetAccentable()
        }
        .gaugeStyle(.accessoryCircular)
        .tint(WatchPalette.health)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.value.map { Text("Energy \($0)") } ?? Text("Energy unavailable"))
        .containerBackground(for: .widget) { Color.clear }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Energy", systemImage: "bolt.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WatchPalette.health)
            Text(valueText)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .widgetAccentable()
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .containerBackground(for: .widget) { Color.clear }
    }

    /// "About 31 at bedtime", or how old an estimate is, or why it's empty.
    private var detail: String {
        guard entry.value != nil else { return String(localized: "Open Winday on iPhone") }
        if entry.isEstimate, let updated = entry.updated {
            return String(localized: "Estimate, updated \(WatchFormat.relative(updated, to: entry.date))")
        }
        if let bedtime = entry.bedtime {
            return String(localized: "About \(bedtime.value) at bedtime")
        }
        return String(localized: "Energy now")
    }

    private var inline: some View {
        Text(entry.value.map { _ in String(localized: "Energy \(valueText)") } ?? String(localized: "Energy —"))
            .containerBackground(for: .widget) { Color.clear }
    }
}

struct WatchEnergyWidget: Widget {
    let kind = "WatchEnergyWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchEnergyProvider()) { entry in
            WatchEnergyEntryView(entry: entry)
        }
        .configurationDisplayName("Energy")
        .description("Your body's energy now and where it's heading by bedtime.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}
