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
    /// The Done button's action; nil for an item that only opens Atlas
    /// or was just done.
    var doneAction: NowWidgetSnapshot.DoneAction?
    /// Done from the widget, waiting for the app to plan the next item.
    var isMarkedDone = false

    /// `item` at `date`, with its Done button unless `marks` say it was
    /// just done.
    static func showing(_ item: NowWidgetSnapshot.Item?, at date: Date, marks: [String: Date]) -> NowEntry {
        var entry = NowEntry(date: date, item: item)
        guard let action = item?.doneAction else { return entry }
        if NowWidgetDoneMarks.isMarked(action, at: date, in: marks, calendar: .current) {
            entry.isMarkedDone = true
        } else {
            entry.doneAction = action
        }
        return entry
    }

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
        case .loaded(let snapshot): completion(.showing(snapshot.item(at: now), at: now, marks: NowWidgetDoneMarks.load()))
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
        // A water glass's mark lapses mid-item, so its button comes back
        // at an entry of its own.
        let marks = NowWidgetDoneMarks.load()
        let changes = snapshot.items.map(\.startsAt) + NowWidgetDoneMarks.expiries(marks)
        var entries = ([now] + Set(changes.filter { $0 > now && $0 < snapshot.validUntil }).sorted())
            .map { NowEntry.showing(snapshot.item(at: $0), at: $0, marks: marks) }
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

private extension NowWidgetSnapshot.DoneAction {
    /// What the Done button logs, for VoiceOver.
    var hint: Text {
        switch kind {
        case .usualMeal: Text("Logs your usual meal")
        case .prepBox: Text("Logs the prep box as eaten")
        case .water: Text("Logs a glass of water")
        case .dose: Text("Logs the dose as taken")
        case .supplements: Text("Marks the supplements taken")
        case .habit: Text("Marks the habit done")
        }
    }
}

private extension NowEntry {
    var isSensitive: Bool { item?.isSensitive ?? false }
    /// A pills icon alone gives a dose away on a locked lock screen, so
    /// a sensitive item shows a neutral one.
    var glyph: String {
        if isMarkedDone { return "checkmark" }
        return isSensitive ? "checklist" : item?.systemImage ?? "sparkles"
    }
    var title: String { item?.title ?? String(localized: "Open Winday to plan today") }
    /// The inline family has no eyebrow to say "Done", so a marked item
    /// says it in the line itself rather than still reading as a to-do.
    var inlineTitle: String {
        isMarkedDone ? String(localized: "Done: \(title)", comment: "Lock-screen inline Now widget after its item was marked done. Value: the item, such as Log lunch.") : title
    }
    var eyebrow: LocalizedStringKey {
        if item?.isDone == true || isMarkedDone { return "Done" }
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
                // The button takes the room of a line.
                .lineLimit(entry.doneAction == nil ? 3 : 2)
                .minimumScaleFactor(0.8)
                .privacySensitive(entry.isSensitive)
            if let detail = entry.item?.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(entry.doneAction == nil ? 2 : 1)
                    .padding(.top, 2)
                    .privacySensitive(entry.isSensitive)
            }
            Spacer(minLength: 0)
            if let action = entry.doneAction {
                Button(intent: CompleteNowItemIntent(action)) {
                    Label("Done", systemImage: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WidgetPalette.accent)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(WidgetPalette.accent.opacity(0.16)))
                        .widgetAccentable()
                        // The capsule stays 32 pt; the tap area is the 44 pt
                        // minimum, so a near miss marks done instead of
                        // opening the app.
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(action.hint)
            }
        }
        .widgetBackdrop(WidgetPalette.accent)
    }
}

private struct RectangularNowView: View {
    let entry: NowEntry

    var body: some View {
        HStack(spacing: 6) {
            text
            if let action = entry.doneAction {
                Button(intent: CompleteNowItemIntent(action)) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .widgetAccentable()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Done"))
                .accessibilityHint(action.hint)
            }
        }
    }

    private var text: some View {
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
        Label(entry.inlineTitle, systemImage: entry.glyph)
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
