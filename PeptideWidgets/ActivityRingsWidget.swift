import OSLog
import SwiftUI
import WidgetKit

// MARK: - Timeline Entry

struct ActivityRingsEntry: TimelineEntry {
    let date: Date
    /// Nil until the app has read the rings from Health once.
    let rings: ActivityRingsSnapshot?
    /// The snapshot couldn't be read: the views draw redacted, not empty.
    var isUnavailable = false

    static var placeholder: ActivityRingsEntry {
        ActivityRingsEntry(date: .now, rings: ActivityRingsSnapshot(
            day: Calendar.current.startOfDay(for: .now),
            move: .init(value: 412, goal: 600),
            moveUnit: .kilocalories,
            exercise: .init(value: 24, goal: 30),
            stand: .init(value: 8, goal: 12)
        ))
    }
}

// MARK: - Timeline Provider

struct ActivityRingsTimelineProvider: TimelineProvider {
    private static let log = Logger(subsystem: "com.peptidesai.app", category: "ActivityRingsWidget")

    func placeholder(in context: Context) -> ActivityRingsEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (ActivityRingsEntry) -> Void) {
        guard !context.isPreview else { return completion(.placeholder) }
        completion(Self.entries(from: Self.load(), at: .now)[0])
    }

    /// The app reloads this widget whenever the rings change; the only
    /// change the widget makes on its own is emptying them at midnight.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ActivityRingsEntry>) -> Void) {
        let now = Date.now
        let result = Self.load()
        let entries = Self.entries(from: result, at: now)
        if case .unreadable = result {
            let retry = now.addingTimeInterval(TimeInterval(WidgetStore.unreadableRetryMinutes * 60))
            return completion(Timeline(entries: entries, policy: .after(retry)))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    private static func entries(from result: LoadResult, at now: Date) -> [ActivityRingsEntry] {
        switch result {
        case .loaded(let snapshot):
            let midnight = WidgetData.nextMidnight(after: now)
            return [now, midnight].map { ActivityRingsEntry(date: $0, rings: snapshot.forDisplay(at: $0)) }
        case .missing:
            return [ActivityRingsEntry(date: now, rings: nil)]
        case .unreadable:
            var entry = ActivityRingsEntry.placeholder
            entry.isUnavailable = true
            return [entry]
        }
    }

    private enum LoadResult {
        case loaded(ActivityRingsSnapshot)
        /// The app hasn't read Health on this build yet.
        case missing
        /// Still protected before first unlock, or no longer decodes.
        case unreadable
    }

    private static func load() -> LoadResult {
        guard let url = ActivityRingsSnapshot.fileURL else {
            log.error("App Group container unavailable; activity snapshot unreadable")
            return .unreadable
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            return .loaded(try ActivityRingsSnapshot.decoded(from: Data(contentsOf: url)))
        } catch {
            log.error("activity snapshot unreadable: \(error.localizedDescription, privacy: .public)")
            return .unreadable
        }
    }
}

// MARK: - Rings

/// Move, Exercise and Stand, outermost first, as on the Watch.
enum ActivityRingKind: CaseIterable {
    case move, exercise, stand

    var tint: Color {
        switch self {
        case .move: WidgetPalette.move
        case .exercise: WidgetPalette.exercise
        case .stand: WidgetPalette.stand
        }
    }

    /// The Watch's own ring glyphs: an arrow on, a double chevron, an
    /// arrow up.
    var glyph: String {
        switch self {
        case .move: "arrow.right"
        case .exercise: "chevron.right.2"
        case .stand: "arrow.up"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .move: "Move"
        case .exercise: "Exercise"
        case .stand: "Stand"
        }
    }
}

private extension ActivityRingsSnapshot {
    func ring(_ kind: ActivityRingKind) -> Ring {
        switch kind {
        case .move: move
        case .exercise: exercise
        case .stand: stand
        }
    }
}

private extension ActivityRingsEntry {
    func progress(_ kind: ActivityRingKind) -> Double {
        rings?.ring(kind).progress ?? 0
    }
}

/// One Activity ring. The track is the ring's own colour, dimmed, as on
/// the Watch, so an empty ring still says which one it is. In full
/// colour the arc carries the app's raised finish and the soft glow of
/// the glance rings. Past its goal it runs another lap, drawn over the
/// full ring with a shadow cast ahead of its tip, as on the Watch, so a
/// closed ring still shows how far past it is.
struct ActivityRing: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme
    let progress: Double
    let tint: Color
    let lineWidth: CGFloat

    var body: some View {
        let firstLap = min(max(progress, 0), 1)
        ZStack {
            track
            if renderingMode == .fullColor, firstLap > 0 {
                arc(to: firstLap)
                    .blur(radius: lineWidth * 0.8)
                    .opacity(colorScheme == .dark ? 0.45 : 0.2)
            }
            RaisedArc(progress: firstLap, lineWidth: lineWidth) { arc(to: firstLap) }
            if progress > 1 {
                lap(to: progress - progress.rounded(.down))
            }
        }
    }

    /// The lap past the goal: the fraction beyond the last whole lap,
    /// with its tip's shadow falling forward onto the ring below.
    private func lap(to end: Double) -> some View {
        GeometryReader { proxy in
            let radius = (min(proxy.size.width, proxy.size.height) - lineWidth) / 2
            let angle = CGFloat(Angle(degrees: end * 360 - 90).radians)
            let tip = CGPoint(
                x: proxy.size.width / 2 + radius * cos(angle),
                y: proxy.size.height / 2 + radius * sin(angle)
            )
            // Direction of travel at the tip, clockwise.
            let ahead = CGSize(width: -sin(angle), height: cos(angle))
            ZStack {
                Circle()
                    .fill(tint)
                    .frame(width: lineWidth, height: lineWidth)
                    .shadow(
                        color: renderingMode == .fullColor ? .black.opacity(0.6) : .clear,
                        radius: lineWidth * 0.22,
                        x: ahead.width * lineWidth * 0.22,
                        y: ahead.height * lineWidth * 0.22
                    )
                    .position(tip)
                arc(to: end)
            }
            .mask { band }
        }
        .widgetAccentable()
    }

    private var band: some View {
        Circle().inset(by: lineWidth / 2).stroke(lineWidth: lineWidth)
    }

    /// Sunk into the card in dark mode, where the groove's light lip
    /// reads as depth; flat in light mode, where it read as a grey
    /// outline around every ring.
    @ViewBuilder private var track: some View {
        let dimmed = tint.opacity(colorScheme == .dark ? 0.24 : 0.18)
        if renderingMode == .fullColor, colorScheme == .dark {
            Circle().inset(by: lineWidth / 2).stroke(
                dimmed
                    .shadow(.inner(color: WidgetPalette.groove, radius: lineWidth * 0.12, y: lineWidth * 0.14))
                    .shadow(.inner(color: WidgetPalette.grooveLip, radius: lineWidth * 0.06, y: -lineWidth * 0.06)),
                lineWidth: lineWidth
            )
        } else {
            band.foregroundStyle(dimmed)
        }
    }

    private func arc(to end: Double) -> some View {
        Circle()
            .inset(by: lineWidth / 2)
            .trim(from: 0, to: end)
            .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }
}

/// The three rings nested, sized from whatever square they are given.
/// Stroke and gap scale with the stack, so the hole stays about a fifth
/// of the diameter at every size, as on the Watch.
struct ActivityRingStack: View {
    let entry: ActivityRingsEntry
    var strokeRatio: CGFloat = 0.115
    var gapRatio: CGFloat = 0.02

    var body: some View {
        GeometryReader { proxy in
            let diameter = min(proxy.size.width, proxy.size.height)
            let lineWidth = diameter * strokeRatio
            let step = lineWidth + diameter * gapRatio
            ZStack {
                ForEach(Array(ActivityRingKind.allCases.enumerated()), id: \.offset) { index, kind in
                    let size = diameter - 2 * CGFloat(index) * step
                    ActivityRing(progress: entry.progress(kind), tint: kind.tint, lineWidth: lineWidth)
                        .frame(width: size, height: size)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - Figures

/// "/600 kcal", "/30 min", "/12 h": the goal after the figure, grouped
/// like the figure. Just the unit when Health has no goal for the ring.
private func goalSuffix(_ kind: ActivityRingKind, goal: Int, moveUnit: ActivityRingsSnapshot.MoveUnit) -> Text {
    guard goal > 0 else { return unitLabel(kind, moveUnit: moveUnit) }
    let figure = compactFigure(goal, from: 10_000)
    return switch kind {
    case .move where moveUnit == .kilocalories: Text("/\(figure) kcal")
    case .move, .exercise: Text("/\(figure) min")
    case .stand: Text("/\(figure) h")
    }
}

/// The unit alone, under a figure in the small widget.
private func unitLabel(_ kind: ActivityRingKind, moveUnit: ActivityRingsSnapshot.MoveUnit) -> Text {
    switch kind {
    case .move where moveUnit == .kilocalories: Text("kcal")
    case .move, .exercise: Text("min")
    case .stand: Text("h")
    }
}

/// Grouped below `threshold` ("1 385"), compact from it ("1,4k",
/// "12k"), so a long figure keeps the size of its neighbours instead
/// of shrinking to fit its column. A decimal only below 10 000:
/// "12,4k" is as wide as the figure it replaces. A literal "k", like
/// `WidgetFormat.volume`: the compact notation reads "1,4 tn" in
/// Swedish, which looks like tonnes.
func compactFigure(_ value: Int, from threshold: Int, locale: Locale = .autoupdatingCurrent) -> String {
    guard value >= threshold else { return value.formatted(.number.locale(locale)) }
    let decimals = value < 10_000 ? 0...1 : 0...0
    return (Double(value) / 1_000).formatted(.number.precision(.fractionLength(decimals)).locale(locale)) + "k"
}

private extension ActivityRingsSnapshot {
    func value(_ kind: ActivityRingKind) -> Int { Int(ring(kind).value) }
    func goal(_ kind: ActivityRingKind) -> Int { Int(ring(kind).goal) }

    /// The medium widget has room for four digits; the small widget's
    /// thirds and the lock screen's text column compact from 1 000.
    func figure(_ kind: ActivityRingKind, compactFrom threshold: Int = 10_000) -> String {
        compactFigure(value(kind), from: threshold)
    }

    func goalFigure(_ kind: ActivityRingKind, compactFrom threshold: Int = 10_000) -> String {
        compactFigure(goal(kind), from: threshold)
    }
}

/// The whole widget read as one sentence.
private func spokenSummary(_ rings: ActivityRingsSnapshot?) -> Text {
    guard let rings else { return Text("Connect Health in Winday to show your Activity rings") }
    let move = rings.moveUnit == .kilocalories
        ? Text("Move \(rings.value(.move)) of \(rings.goal(.move)) calories")
        : Text("Move \(rings.value(.move)) of \(rings.goal(.move)) minutes")
    let exercise = Text("Exercise \(rings.value(.exercise)) of \(rings.goal(.exercise)) minutes")
    let stand = Text("Stand \(rings.value(.stand)) of \(rings.goal(.stand)) hours")
    return Text("\(move), \(exercise), \(stand)")
}

/// The empty state: "Connect Health", and in the medium widget a
/// second line saying where.
private struct ConnectHealthPrompt: View {
    var showsHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Connect Health")
                .font(showsHint ? .headline : .footnote.weight(.semibold))
            if showsHint {
                Text("Tap to open Winday")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(WidgetPalette.quiet)
            }
        }
        .lineLimit(2)
        .minimumScaleFactor(0.8)
    }
}

// MARK: - Home Screen

/// The rings as large as the widget allows, each figure under them in
/// its ring's colour.
struct SmallActivityRingsView: View {
    let entry: ActivityRingsEntry
    private static let figuresHeight: CGFloat = 36

    var body: some View {
        VStack(spacing: 8) {
            ActivityRingStack(entry: entry)
                .frame(maxWidth: .infinity)
                .layoutPriority(-1)
            if let rings = entry.rings {
                HStack(spacing: 2) {
                    ForEach(ActivityRingKind.allCases, id: \.self) { kind in
                        VStack(spacing: 0) {
                            Text(verbatim: rings.figure(kind, compactFrom: 1_000))
                                .font(.system(.callout, design: .rounded, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(kind.tint)
                                .widgetAccentable()
                            // The glyph tells the columns apart without colour,
                            // and Move from Exercise when both count minutes.
                            HStack(spacing: 2) {
                                Image(systemName: kind.glyph)
                                    .font(.system(.caption2, weight: .bold))
                                    .foregroundStyle(kind.tint)
                                    .widgetAccentable()
                                unitLabel(kind, moveUnit: rings.moveUnit)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(WidgetPalette.quiet)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .frame(height: Self.figuresHeight)
            } else {
                // Same height as the figures, so the rings don't move
                // when the data arrives.
                ConnectHealthPrompt()
                    .foregroundStyle(WidgetPalette.quiet)
                    .frame(height: Self.figuresHeight)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary(entry.rings))
        .widgetBackdrop(WidgetPalette.move)
    }
}

/// Rings on the left; on the right one row per ring: its name, the
/// figure in the ring's colour and the goal after it.
struct MediumActivityRingsView: View {
    let entry: ActivityRingsEntry

    var body: some View {
        HStack(spacing: 18) {
            ActivityRingStack(entry: entry)
                .frame(maxHeight: .infinity)
            if let rings = entry.rings {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(ActivityRingKind.allCases, id: \.self) { kind in
                        if kind != .move { Spacer(minLength: 2) }
                        RingRow(kind: kind, rings: rings)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Three two-line rows fill the 126pt height at Large; any
                // larger and they'd run past the margins, since the
                // widget doesn't grow.
                .dynamicTypeSize(...DynamicTypeSize.large)
            } else {
                // Where the figures would start, so the empty state
                // keeps the layout's left edge.
                ConnectHealthPrompt(showsHint: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary(entry.rings))
        .widgetBackdrop(WidgetPalette.move)
    }
}

private struct RingRow: View {
    let kind: ActivityRingKind
    let rings: ActivityRingsSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label {
                Text(kind.title)
            } icon: {
                Image(systemName: kind.glyph)
                    .foregroundStyle(kind.tint)
                    .widgetAccentable()
            }
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.semibold))
            .textCase(.uppercase)
            .tracking(0.5)
            .foregroundStyle(WidgetPalette.quiet)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(verbatim: rings.figure(kind))
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(kind.tint)
                    .widgetAccentable()
                goalSuffix(kind, goal: rings.goal(kind), moveUnit: rings.moveUnit)
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.quiet)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

// MARK: - Lock Screen

struct CircularActivityRingsView: View {
    let entry: ActivityRingsEntry

    var body: some View {
        ActivityRingStack(entry: entry, strokeRatio: 0.125, gapRatio: 0.025)
            .padding(2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenSummary(entry.rings))
            .accessoryBackdrop()
    }
}

struct RectangularActivityRingsView: View {
    let entry: ActivityRingsEntry

    var body: some View {
        HStack(spacing: 8) {
            ActivityRingStack(entry: entry, strokeRatio: 0.125, gapRatio: 0.025)
            if let rings = entry.rings {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(ActivityRingKind.allCases, id: \.self) { kind in
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Image(systemName: kind.glyph)
                                .font(.caption2.weight(.bold))
                                .frame(width: 12)
                            // No unit: the glyph says which ring, and
                            // "1 385/600 kcal" doesn't fit beside the rings.
                            HStack(alignment: .firstTextBaseline, spacing: 1) {
                                Text(verbatim: rings.figure(kind, compactFrom: 1_000))
                                    .font(.headline)
                                if rings.goal(kind) > 0 {
                                    Text(verbatim: "/\(rings.goalFigure(kind, compactFrom: 1_000))")
                                        .font(.caption)
                                }
                            }
                        }
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }
                }
            } else {
                ConnectHealthPrompt()
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary(entry.rings))
        .accessoryBackdrop()
    }
}

struct InlineActivityRingsView: View {
    let entry: ActivityRingsEntry

    var body: some View {
        Group {
            if let rings = entry.rings {
                rings.moveUnit == .kilocalories
                    ? Text("\(rings.value(.move)) kcal · \(rings.value(.exercise)) min · \(rings.value(.stand)) h")
                    : Text("\(rings.value(.move)) min · \(rings.value(.exercise)) min · \(rings.value(.stand)) h")
            } else {
                Text("Activity rings")
            }
        }
        .accessibilityLabel(spokenSummary(entry.rings))
        .accessoryBackdrop()
    }
}

// MARK: - Widget

struct ActivityRingsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ActivityRingsEntry

    var body: some View {
        switch family {
        case .systemMedium: MediumActivityRingsView(entry: entry)
        case .accessoryCircular: CircularActivityRingsView(entry: entry)
        case .accessoryRectangular: RectangularActivityRingsView(entry: entry)
        case .accessoryInline: InlineActivityRingsView(entry: entry)
        default: SmallActivityRingsView(entry: entry)
        }
    }
}

struct ActivityRingsWidget: Widget {
    let kind = ActivityRingsSnapshot.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ActivityRingsTimelineProvider()) { entry in
            ActivityRingsWidgetView(entry: entry)
                .redacted(reason: entry.isUnavailable ? .placeholder : [])
                .widgetURL(WidgetDeepLink.biology)
        }
        .configurationDisplayName("Activity rings")
        .description("Move, Exercise and Stand from your Apple Watch.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}
