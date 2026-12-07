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

/// Train's lit hero: the week as seven day marks, with the count against
/// the week's training-days goal, the same one Today's ring uses. Same
/// accent body and lift as Today's hero, and the same tilt with the phone.
/// An empty week sits on a dark lit glass instead: a saturated slab for
/// nothing done yet shouts louder than the start button under it, but a
/// flat card made the tab's first screen read as a form.
///
/// The day marks are physical: a trained day is a raised, lit pill and an
/// open day a slot cut into the card. They float a few points over the
/// card as the phone tips, so the card reads as two layers.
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

    /// Tilts like Today's hero while on screen; screenshots need still frames.
    private var isLive: Bool {
        isOnScreen && isShown && !reduceMotion && !ScreenshotMode.shared.isEnabled
    }

    private var trainedCount: Int { summary.trainedDays.count }
    private var isEmptyWeek: Bool { summary.workoutCount == 0 }
    private var ink: Color { isEmptyWeek ? AppColor.textPrimary : AppColor.onAccent }
    // 0.9, not lower: at 0.78 the 11 pt "This week" eyebrow on the lit
    // card fell just short of the audit's contrast bar.
    private var softInk: Color { isEmptyWeek ? AppColor.textSecondary : AppColor.onAccent.opacity(0.9) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("This week")
                .font(AppFont.eyebrow)
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(softInk)
            headline
            dayMarks
                .tiltParallax(depth: 4)
                .accessibilityHidden(true)
            footer
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isEmptyWeek {
                TrainQuietHeroSurface()
            } else {
                TrainHeroSurface()
            }
        }
        // Train's scroll view starts under the tab's pills, so the card
        // rests where Today's would already be folding away.
        .heroTilt(isLive: isLive, foldsOnScroll: false)
        .onScrollVisibilityChange { isOnScreen = $0 }
        .onAppear { isShown = true }
        .onDisappear { isShown = false }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("train-weekly-goal")
    }

    /// The number outweighs its label: a light numeral beside regular
    /// text read as two equal words.
    private var headline: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            headlineNumber(Text("\(trainedCount)/\(target)"))
            Text("Training days")
                .font(AppFont.subheadline)
                .foregroundStyle(softInk)
        }
        .foregroundStyle(ink)
        .appAnimation(AppAnimation.springSnappy, value: trainedCount)
    }

    private func headlineNumber(_ value: Text) -> some View {
        value
            .font(AppFont.statValueSmall.weight(.semibold))
            .monospacedDigit()
            .contentTransition(.numericText())
    }

    private var dayMarks: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(summary.days, id: \.self) { day in
                dayColumn(day)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// A raised pill for a day trained, a slot for one still open; today's
    /// slot has a lit rim so the eye finds where the week stands.
    private func dayColumn(_ day: Date) -> some View {
        let trained = summary.trainedDays.contains(day)
        let isToday = day == summary.today
        let symbol = calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: day) - 1]
        return VStack(spacing: Spacing.sm) {
            DayMark(trained: trained, isToday: isToday, ink: ink, onAccent: !isEmptyWeek)
                .frame(width: Spacing.md, height: markHeight)
            Text(symbol)
                .font(AppFont.caption2.weight(isToday ? .bold : .regular))
                .foregroundStyle(isToday ? ink : softInk)
        }
    }

    @ViewBuilder
    private var footer: some View {
        let reached = trainedCount >= target
        Group {
            if reached {
                Text("Goal reached")
            } else if summary.workoutCount > 0 {
                Text("\(durationLabel) · \(unit.weightLabel(summary.volumeKg))")
                    .monospacedDigit()
            } else {
                Text("Your week fills in as you train.")
            }
        }
        .font(AppFont.footnote)
        .foregroundStyle(softInk)
    }

    private var durationLabel: String {
        Duration.seconds(summary.seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// The accent body Today's hero uses — key light top left, shade bottom
/// right, gloss and a lit rim — without the drift, so it sits still.
private struct TrainHeroSurface: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Spacing.sheetCornerRadius, style: .continuous)
        mesh
            .clipShape(shape)
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: [AppColor.onAccent.opacity(0.14), AppColor.onAccent.opacity(0)],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [AppColor.onAccent.opacity(0.36), AppColor.onAccent.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
            .appShadow(AppShadow.paperContact)
            .appShadow(AppShadow.heroLift)
    }

    private var mesh: MeshGradient {
        // Light mode keeps the falloff shallow, as on Today.
        let light = colorScheme == .light
        let deep = AppColor.accentFill.mix(with: AppColor.accentDeep, by: light ? 0.2 : 1)
        let fill = AppColor.accentFill
        let sheen = AppColor.accentFill.mix(with: AppColor.accentSheen, by: light ? 0.6 : 0.8)
        return MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.5, 0.5], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ],
            colors: [
                sheen, sheen, fill,
                sheen, fill, fill,
                fill, fill, deep,
            ]
        )
    }
}

/// One day of the week as an object on the card: a raised pill lit from the
/// top left when trained, a slot sunk into the card when not. Same light as
/// the raised rings, so the tab's depth has one source.
private struct DayMark: View {
    let trained: Bool
    let isToday: Bool
    let ink: Color
    /// On the accent body the slot is the deep accent, not the neutral track.
    let onAccent: Bool

    var body: some View {
        let shape = Capsule(style: .continuous)
        if trained {
            shape
                .fill(ink)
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
                .fill(RaisedRingFinish.groove(slotFill, strokeWidth: Spacing.md))
                .overlay {
                    if isToday {
                        // Today is the one lit point on an empty week.
                        shape.fill(todayRim.opacity(0.22))
                        shape.strokeBorder(todayRim, lineWidth: 1.5)
                    }
                }
                .shadow(color: isToday && !onAccent ? AppColor.accentPrimary.opacity(0.6) : .clear, radius: 8)
        }
    }

    private var slotFill: Color {
        onAccent ? AppColor.accentDeep.opacity(0.55) : AppColor.track
    }

    private var todayRim: Color {
        onAccent ? ink.opacity(0.9) : AppColor.accentPrimary
    }
}

/// The empty week's card: the page's dark glass with the accent's light
/// falling on it from the top left, a gloss across the top and a lit rim.
/// Depth from light rather than shadow, which barely shows on a near-black
/// page.
private struct TrainQuietHeroSurface: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Spacing.sheetCornerRadius, style: .continuous)
        let light = colorScheme == .light
        Color.clear
            .glassSurface(cornerRadius: Spacing.sheetCornerRadius, tinted: true)
            .overlay {
                shape.fill(RadialGradient(
                    colors: [AppColor.accentPrimary.opacity(light ? 0.12 : 0.22), .clear],
                    center: .topLeading,
                    startRadius: 0,
                    endRadius: 320
                ))
            }
            .overlay {
                shape.fill(LinearGradient(
                    colors: [AppColor.ringCrest.opacity(light ? 0.6 : 0.3), .clear],
                    startPoint: .top,
                    endPoint: .center
                ))
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [AppColor.accentPrimary.opacity(light ? 0.25 : 0.4), AppColor.glassBorder],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
            .appShadow(AppShadow.paperContact)
            .appShadow(AppShadow.paperAmbient)
    }
}
