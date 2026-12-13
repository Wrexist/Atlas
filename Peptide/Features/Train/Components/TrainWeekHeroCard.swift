import SwiftUI

/// The calendar week at a glance, computed once per training revision so
/// the hero never scans history in `body`.
struct TrainWeekSummary: Equatable {
    /// The seven days of the week holding `now`, from the calendar's own
    /// first weekday.
    let days: [Date]
    let trainedDays: Set<Date>
    let today: Date
    let workoutCount: Int
    let seconds: Int
    let volumeKg: Double

    static let empty = TrainWeekSummary(days: [], trainedDays: [], today: Date(), workoutCount: 0, seconds: 0, volumeKg: 0)

    static func make(from sessions: [WorkoutSession], now: Date = Date(), calendar: Calendar) -> TrainWeekSummary {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return .empty }
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
        let inWeek = sessions.filter { !$0.isActive && $0.dayAnchor >= week.start && $0.dayAnchor < week.end }
        return TrainWeekSummary(
            days: days,
            trainedDays: Set(inWeek.map { $0.day(in: calendar) }),
            today: calendar.startOfDay(for: now),
            workoutCount: inWeek.count,
            seconds: inWeek.reduce(0) { $0 + $1.elapsedSeconds() },
            volumeKg: inWeek.reduce(0) { $0 + $1.totalVolumeKg }
        )
    }
}

/// Train's week hero in the At a glance language: glass with the lit rim,
/// the count against the week's training-days goal (the same one Today's
/// ring uses) counting up, and the week as seven day marks. A trained day
/// is a raised accent pill, an open day a slot cut into the card, and the
/// marks grow in one after another as the card lands. They float a few
/// points over the card as the phone tips, so the card reads as two layers.
struct TrainWeekHeroCard: View {
    let summary: TrainWeekSummary
    /// The week's training-days goal, the same one Today's ring uses.
    let target: Int
    let unit: MeasurementUnit
    var calendar: Calendar = .current

    @ScaledMetric(relativeTo: .caption2) private var markHeight: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOnScreen = true
    @State private var isShown = false
    @State private var grown = false

    /// Tilts like Today's hero while on screen; screenshots need still frames.
    private var isLive: Bool {
        isOnScreen && isShown && !reduceMotion && !ScreenshotMode.shared.isEnabled
    }

    private var trainedCount: Int { summary.trainedDays.count }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("This week")
                .font(AppFont.eyebrow)
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(AppColor.textSecondary)
            headline
            dayMarks
                .tiltParallax(depth: 4)
                .accessibilityHidden(true)
            footer
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glanceSurface()
        // Train's scroll view starts under the tab's pills, so the card
        // rests where Today's would already be folding away.
        .heroTilt(isLive: isLive, foldsOnScroll: false)
        .onScrollVisibilityChange { isOnScreen = $0 }
        .onAppear {
            isShown = true
            grown = true
        }
        .onDisappear { isShown = false }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("train-weekly-goal")
    }

    /// The number outweighs its label: a light numeral beside regular
    /// text read as two equal words.
    private var headline: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            CountUpNumber(value: trainedCount) { Text("\($0)/\(target)") }
                .font(AppFont.statValueSmall.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.textPrimary)
            Text("Training days")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        }
    }

    private var dayMarks: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(Array(summary.days.enumerated()), id: \.element) { index, day in
                dayColumn(day, index: index)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// A raised pill for a day trained, a slot for one still open; today's
    /// slot has a lit rim so the eye finds where the week stands.
    private func dayColumn(_ day: Date, index: Int) -> some View {
        let trained = summary.trainedDays.contains(day)
        let isToday = day == summary.today
        let symbol = calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: day) - 1]
        return VStack(spacing: Spacing.sm) {
            DayMark(trained: trained, isToday: isToday)
                .frame(width: Spacing.md, height: markHeight)
                .scaleEffect(x: 1, y: grown || reduceMotion ? 1 : 0.02, anchor: .bottom)
                .animation(
                    AppAnimation.motionAware(AppAnimation.staggered(index: index), reduceMotion: reduceMotion),
                    value: grown
                )
            Text(symbol)
                .font(AppFont.caption2.weight(isToday ? .bold : .regular))
                .foregroundStyle(isToday ? AppColor.textPrimary : AppColor.textSecondary)
        }
    }

    @ViewBuilder
    private var footer: some View {
        let reached = trainedCount >= target
        Group {
            if reached {
                Text("Goal reached")
            } else if summary.workoutCount > 0 {
                Text("\(durationLabel) · \(unit.workoutVolumeLabel(summary.volumeKg))")
                    .monospacedDigit()
            } else {
                Text("Your week fills in as you train.")
            }
        }
        .font(AppFont.footnote)
        .foregroundStyle(AppColor.textSecondary)
    }

    private var durationLabel: String {
        Duration.seconds(summary.seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// One day of the week as an object on the card: a raised accent pill lit
/// from the top left when trained, a slot sunk into the card when not. Same
/// light as the raised rings, so the tab's depth has one source.
private struct DayMark: View {
    let trained: Bool
    let isToday: Bool

    var body: some View {
        let shape = Capsule(style: .continuous)
        if trained {
            shape
                .fill(AppColor.accentPrimary)
                .overlay {
                    shape.fill(LinearGradient(
                        colors: [AppColor.ringSheen, .clear, AppColor.ringShade],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                }
                .overlay(alignment: .top) {
                    // The crest: a soft highlight down the pill's lit side.
                    Capsule(style: .continuous)
                        .fill(AppColor.ringCrest)
                        .frame(width: Spacing.xxs)
                        .padding(.vertical, Spacing.xs)
                        .blur(radius: 0.5)
                        .offset(x: -Spacing.xxs / 2)
                }
                .appShadow(AppShadow.ringRaise)
        } else {
            shape
                .fill(RaisedRingFinish.groove(AppColor.track, strokeWidth: Spacing.md))
                .overlay {
                    if isToday {
                        // Today is the one lit point in the open days.
                        shape.fill(AppColor.accentPrimary.opacity(0.22))
                        shape.strokeBorder(AppColor.accentPrimary, lineWidth: 1.5)
                    }
                }
        }
    }
}
