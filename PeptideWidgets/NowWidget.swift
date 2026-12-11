import OSLog
import SwiftUI
import WidgetKit

// MARK: - Timeline Entry

struct NowEntry: TimelineEntry {
    let date: Date
    /// Nil when the app hasn't planned today yet (a new day, a fresh
    /// install): the widget asks to open Atlas.
    let item: NowWidgetSnapshot.Item?
    /// The snapshot couldn't be read, before first unlock: the views draw
    /// redacted rather than claim there's no plan.
    var isUnavailable = false

    /// Up the Smart Stack while the item has just come due.
    var relevance: TimelineEntryRelevance? {
        guard !isUnavailable, let item else { return nil }
        return WidgetRelevanceEngine
            .now(isDue: item.isDue, isDone: item.isDone, startsAt: item.startsAt, at: date)
            .timelineRelevance
    }

    static var placeholder: NowEntry {
        NowEntry(date: .now, item: NowWidgetSnapshot.Item(
            startsAt: .now,
            title: String(localized: "Log lunch"),
            detail: nil,
            systemImage: "sun.max.fill",
            isDue: true,
            isSensitive: false
        ))
    }
}

// MARK: - Timeline Provider

struct NowTimelineProvider: TimelineProvider {
    private static let log = Logger(subsystem: "com.peptidesai.app", category: "NowWidget")

    func placeholder(in context: Context) -> NowEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (NowEntry) -> Void) {
        guard !context.isPreview else { return completion(.placeholder) }
        let now = Date.now
        switch Self.load() {
        case .loaded(let snapshot): completion(NowEntry(date: now, item: snapshot.item(at: now)))
        case .missing: completion(NowEntry(date: now, item: nil))
        case .unreadable: completion(Self.unavailable)
        }
    }

    /// One entry per change of the top action, written ahead by the app
    /// through the next morning. Past that the plan is stale, so the
    /// timeline ends and the widget asks to open Atlas until the app
    /// writes a new one (the plan needs Today's data, which only the open
    /// app reads). No file yet waits for the app's write, which reloads
    /// the widget; a file that can't be read yet, before first unlock,
    /// is retried.
    func getTimeline(in context: Context, completion: @escaping (Timeline<NowEntry>) -> Void) {
        let now = Date.now
        let snapshot: NowWidgetSnapshot
        switch Self.load() {
        case .missing:
            return completion(Timeline(entries: [NowEntry(date: now, item: nil)], policy: .never))
        case .unreadable:
            let retry = now.addingTimeInterval(TimeInterval(WidgetStore.unreadableRetryMinutes * 60))
            return completion(Timeline(entries: [Self.unavailable], policy: .after(retry)))
        case .loaded(let loaded):
            snapshot = loaded
        }
        guard now < snapshot.validUntil else {
            return completion(Timeline(entries: [NowEntry(date: now, item: nil)], policy: .never))
        }
        var entries = [NowEntry(date: now, item: snapshot.item(at: now))]
        entries += snapshot.items
            .filter { $0.startsAt > now }
            .map { NowEntry(date: $0.startsAt, item: $0) }
        entries.append(NowEntry(date: snapshot.validUntil, item: nil))
        completion(Timeline(entries: entries, policy: .never))
    }

    private static var unavailable: NowEntry {
        var entry = NowEntry.placeholder
        entry.isUnavailable = true
        return entry
    }

    private enum LoadResult {
        case loaded(NowWidgetSnapshot)
        case missing
        case unreadable
    }

    private static func load() -> LoadResult {
        guard let url = NowWidgetSnapshot.fileURL,
              FileManager.default.fileExists(atPath: url.path)
        else { return .missing }
        do {
            return .loaded(try NowWidgetSnapshot.decoded(from: Data(contentsOf: url)))
        } catch {
            log.error("now snapshot unreadable: \(error.localizedDescription, privacy: .public)")
            return .unreadable
        }
    }
}

// MARK: - Views

private extension NowEntry {
    var isSensitive: Bool { item?.isSensitive ?? false }
    /// A pills icon alone gives a dose away on a locked lock screen, so
    /// a sensitive item shows a neutral one.
    var glyph: String { isSensitive ? "checklist" : item?.systemImage ?? "sparkles" }
    var title: String { item?.title ?? String(localized: "Open Atlas to plan today") }
    var eyebrow: LocalizedStringKey {
        if item?.isDone == true { return "Done" }
        return item?.isDue == false ? "Next" : "Now"
    }
}

private struct SmallNowView: View {
    let entry: NowEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(glyph: entry.glyph, title: entry.eyebrow, tint: WidgetPalette.accent)
            Spacer(minLength: 6)
            Text(entry.title)
                .font(.headline)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .privacySensitive(entry.isSensitive)
            if let detail = entry.item?.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.top, 2)
                    .privacySensitive(entry.isSensitive)
            }
            Spacer(minLength: 0)
        }
        .widgetBackdrop(WidgetPalette.accent)
    }
}

private struct RectangularNowView: View {
    let entry: NowEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(entry.eyebrow, systemImage: entry.glyph)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .widgetAccentable()
            Text(entry.title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .privacySensitive(entry.isSensitive)
            if let detail = entry.item?.detail {
                Text(detail)
                    .font(.caption)
                    .lineLimit(1)
                    .privacySensitive(entry.isSensitive)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InlineNowView: View {
    let entry: NowEntry

    var body: some View {
        Label(entry.title, systemImage: entry.glyph)
            .privacySensitive(entry.isSensitive)
    }
}

struct NowWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NowEntry

    var body: some View {
        switch family {
        case .accessoryRectangular: RectangularNowView(entry: entry).accessoryBackdrop()
        case .accessoryInline: InlineNowView(entry: entry).accessoryBackdrop()
        default: SmallNowView(entry: entry)
        }
    }
}

// MARK: - Widget

struct NowWidget: Widget {
    let kind = NowWidgetSnapshot.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NowTimelineProvider()) { entry in
            NowWidgetView(entry: entry)
                .redacted(reason: entry.isUnavailable ? .placeholder : [])
                .widgetURL(WidgetDeepLink.today)
        }
        .configurationDisplayName("Now")
        .description("The one thing to do next, from today's plan.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}
