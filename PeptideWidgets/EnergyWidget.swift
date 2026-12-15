import OSLog
import SwiftUI
import WidgetKit

// MARK: - Timeline Entry

struct EnergyEntry: TimelineEntry {
    let date: Date
    /// Energy at `date`, 0…100; nil before the app has worked it out
    /// today, or once its curve has run past bedtime.
    let value: Int?
    /// Expected energy at bedtime, when the curve reaches it.
    let bedtime: EnergyWidgetSnapshot.Point?
    /// A dip still to come.
    let dip: EnergyWidgetSnapshot.Point?
    var isUnavailable = false

    static var placeholder: EnergyEntry {
        let now = Date.now
        return EnergyEntry(
            date: now,
            value: 64,
            bedtime: .init(date: now.addingTimeInterval(9 * 3600), value: 31),
            dip: .init(date: now.addingTimeInterval(2 * 3600), value: 55)
        )
    }
}

// MARK: - Timeline Provider

struct EnergyTimelineProvider: TimelineProvider {
    private static let log = Logger(subsystem: "com.peptidesai.app", category: "EnergyWidget")
    /// The curve is stepped through at this pace between app refreshes.
    static let step: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> EnergyEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (EnergyEntry) -> Void) {
        guard !context.isPreview else { return completion(.placeholder) }
        completion(Self.entries(from: Self.load(), at: .now)[0])
    }

    /// One entry a quarter hour along the expected curve to bedtime, then
    /// an empty one; the app reloads the widget when the curve changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<EnergyEntry>) -> Void) {
        let now = Date.now
        let result = Self.load()
        let entries = Self.entries(from: result, at: now)
        if case .unreadable = result {
            let retry = now.addingTimeInterval(TimeInterval(WidgetStore.unreadableRetryMinutes * 60))
            return completion(Timeline(entries: entries, policy: .after(retry)))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    static func entries(from result: LoadResult, at now: Date) -> [EnergyEntry] {
        switch result {
        case .loaded(let snapshot):
            let bedtime = snapshot.ahead.last
            let end = bedtime?.date ?? snapshot.updated.addingTimeInterval(EnergyWidgetSnapshot.staleAfter)
            // Now, then on the curve's own quarter hours.
            let next = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / step).rounded(.down) * step + step)
            var times = [now] + Array(stride(from: next, to: end, by: step))
            // One more past the end, so the widget empties rather than
            // holding the last guess overnight.
            if let last = times.last, last < end { times.append(end.addingTimeInterval(1)) }
            return times.map { time in
                EnergyEntry(
                    date: time,
                    value: snapshot.value(at: time),
                    bedtime: bedtime,
                    dip: snapshot.dip.flatMap { $0.date > time ? $0 : nil }
                )
            }
        case .missing:
            return [EnergyEntry(date: now, value: nil, bedtime: nil, dip: nil)]
        case .unreadable:
            var entry = EnergyEntry.placeholder
            entry.isUnavailable = true
            return [entry]
        }
    }

    enum LoadResult {
        case loaded(EnergyWidgetSnapshot)
        /// The app hasn't worked out energy on this build yet.
        case missing
        /// Still protected before first unlock, or no longer decodes.
        case unreadable
    }

    private static func load() -> LoadResult {
        guard let url = EnergyWidgetSnapshot.fileURL else {
            log.error("App Group container unavailable; energy snapshot unreadable")
            return .unreadable
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            return .loaded(try EnergyWidgetSnapshot.decoded(from: Data(contentsOf: url)))
        } catch {
            log.error("energy snapshot unreadable: \(error.localizedDescription, privacy: .public)")
            return .unreadable
        }
    }
}

// MARK: - Ring

/// The energy ring, in the Today ring's yellow-green.
private struct EnergyRing: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let value: Int?
    let lineWidth: CGFloat

    var body: some View {
        let progress = Double(value ?? 0) / 100
        ZStack {
            Circle()
                .inset(by: lineWidth / 2)
                .stroke(WidgetPalette.energy.opacity(0.22), lineWidth: lineWidth)
            RaisedArc(progress: progress, lineWidth: lineWidth) {
                Circle()
                    .inset(by: lineWidth / 2)
                    .trim(from: 0, to: progress)
                    .stroke(WidgetPalette.energy, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .widgetAccentable()
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

private func percentText(_ value: Int?) -> String {
    value.map { "\($0)%" } ?? "–"
}

private func clock(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}

private func spokenSummary(_ entry: EnergyEntry) -> Text {
    guard let value = entry.value else { return Text("Open Winday to work out your energy") }
    if let bedtime = entry.bedtime {
        return Text("Energy \(value) percent, about \(bedtime.value) percent at \(clock(bedtime.date))")
    }
    return Text("Energy \(value) percent")
}

// MARK: - Home Screen

struct SmallEnergyView: View {
    let entry: EnergyEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    EnergyRing(value: entry.value, lineWidth: 9)
                    Image(systemName: "bolt.fill")
                        .font(.system(.footnote, weight: .bold))
                        .foregroundStyle(WidgetPalette.energy)
                        .widgetAccentable()
                }
                .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: percentText(entry.value))
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .monospacedDigit()
                    Text("Energy")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(WidgetPalette.quiet)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            if entry.value == nil {
                Text("Open Winday to work it out")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WidgetPalette.quiet)
                    .lineLimit(2)
            } else {
                if let dip = entry.dip {
                    Label {
                        Text("Dip ~\(clock(dip.date))")
                    } icon: {
                        Image(systemName: "arrow.down.right")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WidgetPalette.quiet)
                }
                if let bedtime = entry.bedtime {
                    Label {
                        Text("~\(bedtime.value)% at \(clock(bedtime.date))")
                    } icon: {
                        Image(systemName: "moon.fill")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WidgetPalette.quiet)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary(entry))
        .widgetBackdrop(WidgetPalette.energy)
    }
}

// MARK: - Lock Screen

struct CircularEnergyView: View {
    let entry: EnergyEntry

    var body: some View {
        Gauge(value: Double(entry.value ?? 0), in: 0...100) {
            Image(systemName: "bolt.fill")
        } currentValueLabel: {
            Text(verbatim: entry.value.map(String.init) ?? "–")
                .monospacedDigit()
                .privacySensitive()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .accessibilityLabel(spokenSummary(entry))
        .accessoryBackdrop()
    }
}

struct RectangularEnergyView: View {
    let entry: EnergyEntry

    var body: some View {
        HStack(spacing: 8) {
            Gauge(value: Double(entry.value ?? 0), in: 0...100) {
                Image(systemName: "bolt.fill")
            } currentValueLabel: {
                Text(verbatim: entry.value.map(String.init) ?? "–")
                    .monospacedDigit()
                    .privacySensitive()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            VStack(alignment: .leading, spacing: 0) {
                Text("Energy")
                    .font(.headline)
                if let dip = entry.dip {
                    Text("Dip ~\(clock(dip.date))")
                        .font(.caption)
                }
                if let bedtime = entry.bedtime {
                    Text("~\(bedtime.value)% at \(clock(bedtime.date))")
                        .font(.caption)
                        .privacySensitive()
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary(entry))
        .accessoryBackdrop()
    }
}

struct InlineEnergyView: View {
    let entry: EnergyEntry

    var body: some View {
        Group {
            if let value = entry.value {
                Text("Energy \(value)%")
                    .privacySensitive()
            } else {
                Text("Energy")
            }
        }
        .accessibilityLabel(spokenSummary(entry))
        .accessoryBackdrop()
    }
}

// MARK: - Widget

struct EnergyWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: EnergyEntry

    var body: some View {
        switch family {
        case .accessoryCircular: CircularEnergyView(entry: entry)
        case .accessoryRectangular: RectangularEnergyView(entry: entry)
        case .accessoryInline: InlineEnergyView(entry: entry)
        default: SmallEnergyView(entry: entry)
        }
    }
}

struct EnergyWidget: Widget {
    let kind = EnergyWidgetSnapshot.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: EnergyTimelineProvider()) { entry in
            EnergyWidgetView(entry: entry)
                .redacted(reason: entry.isUnavailable ? .placeholder : [])
                .widgetURL(WidgetDeepLink.today)
        }
        .configurationDisplayName("Energy")
        .description("Your energy now, a dip coming and how much is left at bedtime.")
        .supportedFamilies([
            .systemSmall,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}
