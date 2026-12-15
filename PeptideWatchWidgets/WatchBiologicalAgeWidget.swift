import SwiftUI
import WidgetKit

// MARK: - Provider

struct WatchBiologicalAgeEntry: TimelineEntry {
    let date: Date
    let biologicalAge: WatchBiologicalAgeSnapshot?
    /// False before the phone's first push, so the face asks for a sync
    /// rather than reading as an estimate that isn't ready.
    var synced = true

    static let placeholder = WatchBiologicalAgeEntry(
        date: .now,
        biologicalAge: WatchBiologicalAgeSnapshot(value: 31.4, chronologicalAge: 33)
    )
}

/// Biological Age from the snapshot the Watch app mirrors. It moves with
/// 30-day medians, never with the clock, so the timeline holds one entry
/// and waits for `WatchStore.apply` to reload it when the phone pushes.
struct WatchBiologicalAgeProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchBiologicalAgeEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WatchBiologicalAgeEntry) -> Void) {
        completion(context.isPreview ? .placeholder : currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchBiologicalAgeEntry>) -> Void) {
        completion(Timeline(entries: [currentEntry()], policy: .never))
    }

    private func currentEntry() -> WatchBiologicalAgeEntry {
        let data = WatchSnapshotFile.read()
        return WatchBiologicalAgeEntry(date: .now, biologicalAge: data?.biologicalAge, synced: data != nil)
    }
}

// MARK: - Views

struct WatchBiologicalAgeEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchBiologicalAgeEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryInline: inline
            default: rectangular
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: -2) {
                Text(entry.biologicalAge?.formattedValue ?? "—")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .widgetAccentable()
                Text("BIO")
                    .font(.system(.caption2, design: .rounded, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Biological Age", systemImage: "hourglass")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(entry.biologicalAge.map { WatchPalette.biologicalAge($0.comparison) } ?? .secondary)
            if let age = entry.biologicalAge {
                Text(age.formattedValue)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .widgetAccentable()
                Text(age.comparison.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(emptyMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var inline: some View {
        Text(entry.biologicalAge.map { String(localized: "Biological Age \($0.formattedValue)") }
             ?? String(localized: "Biological Age —"))
    }

    /// Not synced, or synced with no estimate to show: locked, or the
    /// baseline is still building on the phone.
    private var emptyMessage: String {
        entry.synced ? String(localized: "Not ready yet") : String(localized: "Open Winday on iPhone")
    }

    private var spoken: String {
        guard let age = entry.biologicalAge else {
            return String(localized: "Biological Age, \(emptyMessage)")
        }
        return String(localized: "Biological Age \(age.formattedValue), \(age.comparison.label)")
    }
}

// MARK: - Widget

struct WatchBiologicalAgeWidget: Widget {
    let kind = "WatchBiologicalAgeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchBiologicalAgeProvider()) { entry in
            WatchBiologicalAgeEntryView(entry: entry)
                .widgetURL(WatchPage.today.url)
        }
        .configurationDisplayName("Biological Age")
        .description("Your Biological Age against your chronological age.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Previews

#Preview("Circular", as: .accessoryCircular) {
    WatchBiologicalAgeWidget()
} timeline: {
    WatchBiologicalAgeEntry.placeholder
    WatchBiologicalAgeEntry(date: .now, biologicalAge: nil)
}

#Preview("Rectangular", as: .accessoryRectangular) {
    WatchBiologicalAgeWidget()
} timeline: {
    WatchBiologicalAgeEntry.placeholder
    WatchBiologicalAgeEntry(date: .now, biologicalAge: WatchBiologicalAgeSnapshot(value: 35.6, chronologicalAge: 34))
    WatchBiologicalAgeEntry(date: .now, biologicalAge: nil, synced: false)
}

#Preview("Inline", as: .accessoryInline) {
    WatchBiologicalAgeWidget()
} timeline: {
    WatchBiologicalAgeEntry.placeholder
}
