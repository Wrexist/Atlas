import SwiftUI

/// The close's last page: the ring draws to the day's result while the
/// number counts up, the earned parts light one by one, the band lands,
/// then one comparison. About two and a half seconds; any tap skips to the
/// end, and Reduce Motion shows the end at once. Below the fold, static,
/// what went well, what to make easier and the next step.
///
/// One accent for every score: a low day gets the same ring and motion,
/// only its words change.
struct DayResultView: View {
    struct Model: Equatable {
        let result: DayResult
        let comparison: DayScoreEngine.Comparison?
        let review: DayReviewEngine.Review
        /// Set only when the day's points crossed a level.
        let levelUp: LevelUp?
        /// Set when this close came back after days without one.
        var comebackPoints: Int?
    }

    struct LevelUp: Equatable {
        let points: Int
        let level: Int
    }

    let model: Model
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var fill = 0.0
    @State private var shown = 0
    @State private var lit = 0
    @State private var landed = false
    @State private var finished = false
    /// Bumped by a skip, so the ring is redrawn at its end rather than
    /// left to finish an animation already under way.
    @State private var ringDraw = 0

    private static let diameter: CGFloat = 168
    private static let stroke: CGFloat = 14
    /// The count-up's steps, the length of the ring's draw between them.
    private static let ticks = 12
    private static let tick: Duration = .milliseconds(100)
    /// The ticks the earned parts light on.
    private static let partTicks = [4, 7, 10]
    private static let landPause: Duration = .milliseconds(300)
    private static let chipPause: Duration = .milliseconds(400)
    /// A score from here lands with the success haptic.
    static let successFrom = 60
    /// At most this many haptics in the whole reveal.
    private static let maxHaptics = 3

    private var parts: [DayScoreEngine.Part] {
        Array(model.result.earnedParts.prefix(Self.partTicks.count))
    }

    private var target: Double { Double(model.result.score) / 100 }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                reveal
                DayReviewCard(review: model.review)
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.xxl)
        }
        .pinnedFooter(fadeHeight: Spacing.md) {
            PrimaryCTAButton(title: "Done", icon: "checkmark", action: onDone)
                .accessibilityIdentifier("day-result-done")
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.md)
        }
        .overlay { confetti }
        .onAppear(perform: showEndForReduceMotion)
        .task { await play() }
    }

    private var reveal: some View {
        VStack(spacing: Spacing.lg) {
            Text("Today's result")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textSecondary)
            ring
            Text(model.result.band.title)
                .font(AppFont.title2)
                .foregroundStyle(AppColor.textPrimary)
                .opacity(landed ? 1 : 0)
                .scaleEffect(landed ? 1 : 0.96)
            if !parts.isEmpty {
                partChips
            }
            if finished {
                chips
                    .transition(.contentAppear)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .onTapGesture(perform: skip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
        .accessibilityIdentifier("day-result")
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(RaisedRingFinish.groove(AppColor.track, strokeWidth: Self.stroke), lineWidth: Self.stroke)
            Group {
                Circle()
                    .trim(from: 0, to: fill)
                    .stroke(AppColor.accentPrimary, style: StrokeStyle(lineWidth: Self.stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .appShadow(AppShadow.ringRaise)
                RaisedRingFinish(progress: fill, diameter: Self.diameter, strokeWidth: Self.stroke, tipColor: AppColor.accentPrimary)
            }
            .id(ringDraw)
            // The ring is a fixed size, so its number stops growing before
            // it reaches the stroke.
            Text(shown, format: .number)
                .font(AppFont.scaled(56, weight: .bold, relativeTo: .largeTitle, in: min(dynamicTypeSize, .xxxLarge)))
                .monospacedDigit()
                .rollingNumber(shown)
                .foregroundStyle(AppColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(Self.stroke * 2)
        }
        .frame(width: Self.diameter, height: Self.diameter)
    }

    /// Side by side while they fit; stacked at large text sizes.
    private var partChips: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.chipSpacing) { partChipRow }
            VStack(spacing: Spacing.chipSpacing) { partChipRow }
        }
    }

    private var partChipRow: some View {
        ForEach(Array(parts.enumerated()), id: \.element) { index, part in
            DayResultChip(title: part.title, systemImage: part.systemImage, isLit: index < lit)
        }
    }

    private var chips: some View {
        VStack(spacing: Spacing.sm) {
            if let comparison = model.comparison {
                DayResultChip(title: Self.title(comparison), systemImage: Self.symbol(comparison), isLit: true)
            }
            if let points = model.comebackPoints {
                DayResultChip(title: Self.comebackTitle(points), systemImage: "arrow.uturn.up.circle.fill", isLit: true)
            }
            if let levelUp = model.levelUp {
                DayResultChip(title: Self.levelUpTitle(levelUp), systemImage: "arrow.up.circle.fill", isLit: true)
            }
        }
    }

    /// Only a personal best after the first week gets the burst.
    @ViewBuilder
    private var confetti: some View {
        if finished, model.comparison == .personalBest, !reduceMotion {
            ConfettiView(colors: [AppColor.accentPrimary, AppColor.accentLight, AppColor.achievement])
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private var accessibilitySummary: String {
        let summary = String(localized: "Today's result: \(model.result.score) of 100, \(model.result.band.title)", comment: "VoiceOver summary of the day's result, e.g. Today's result: 72 of 100, Strong day")
        let chips = [model.comparison.map(Self.title), model.comebackPoints.map(Self.comebackTitle), model.levelUp.map(Self.levelUpTitle)]
        return ([summary] + chips.compactMap { $0 }).joined(separator: ", ")
    }

    private static func comebackTitle(_ points: Int) -> String {
        String(localized: "Comeback +\(points)", comment: "Day result chip when the day was closed again after a few days, e.g. Comeback +10")
    }

    /// The close's own points, when it added any, and the level reached.
    private static func levelUpTitle(_ levelUp: LevelUp) -> String {
        guard levelUp.points > 0 else { return String(localized: "Level \(levelUp.level) reached") }
        return String(localized: "+\(levelUp.points) points · Level \(levelUp.level)", comment: "Day result chip when closing the day crossed a Winday Score level, e.g. +48 points · Level 7")
    }

    static func title(_ comparison: DayScoreEngine.Comparison) -> String {
        switch comparison {
        case .day(let number):
            String(localized: "Day \(number)")
        case .personalBest:
            String(localized: "Personal best")
        case .bestThisWeek:
            String(localized: "Best this week")
        case .aboveAverage(let points):
            String(localized: "+\(points) vs your 7-day average", comment: "Day result chip, e.g. +8 vs your 7-day average")
        }
    }

    private static func symbol(_ comparison: DayScoreEngine.Comparison) -> String {
        switch comparison {
        case .day: "calendar"
        case .personalBest: "trophy.fill"
        case .bestThisWeek: "star.fill"
        case .aboveAverage: "arrow.up.right"
        }
    }

    // MARK: - Sequence

    /// Picks up where it was if the task restarts mid-reveal.
    private func play() async {
        guard !finished else { return }
        AppAnimation.with(AppAnimation.draw) { fill = target }
        // The land always takes one haptic, so the parts get the rest.
        let partHaptics = Self.maxHaptics - 1
        let ticksDone = shown * Self.ticks / max(1, model.result.score)
        for step in stride(from: ticksDone + 1, through: Self.ticks, by: 1) {
            try? await Task.sleep(for: Self.tick)
            guard !finished, !Task.isCancelled else { return }
            shown = model.result.score * step / Self.ticks
            if let index = Self.partTicks.firstIndex(of: step), index < parts.count {
                AppAnimation.with(AppAnimation.springSnappy) { lit = index + 1 }
                if index < partHaptics { Haptics.selection() }
            }
        }
        if !landed {
            try? await Task.sleep(for: Self.landPause)
            guard !finished, !Task.isCancelled else { return }
            AppAnimation.with(AppAnimation.springBouncy) { landed = true }
            landHaptic()
        }
        try? await Task.sleep(for: Self.chipPause)
        guard !finished, !Task.isCancelled else { return }
        AppAnimation.with(AppAnimation.settle) { finished = true }
    }

    /// Reduce Motion starts at the end, set before the first frame so the
    /// ring is never seen empty.
    private func showEndForReduceMotion() {
        guard reduceMotion, !finished else { return }
        showEnd()
        landHaptic()
    }

    /// Any tap jumps to the end; the land's haptic plays if it hadn't yet.
    private func skip() {
        guard !finished else { return }
        let landsNow = !landed
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            ringDraw += 1
            showEnd()
        }
        if landsNow { landHaptic() }
    }

    private func showEnd() {
        fill = target
        shown = model.result.score
        lit = parts.count
        landed = true
        finished = true
    }

    /// Never a warning: a low day lands as softly as any other.
    private func landHaptic() {
        if model.result.score >= Self.successFrom {
            Haptics.success()
        } else {
            Haptics.impact(.light)
        }
    }
}

/// One glass chip on the result page; unlit until its part is reached.
private struct DayResultChip: View {
    let title: String
    let systemImage: String
    let isLit: Bool

    var body: some View {
        Label {
            Text(verbatim: title)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(isLit ? AppColor.accentPrimary : AppColor.textTertiary)
        }
        .font(AppFont.chipText)
        .foregroundStyle(isLit ? AppColor.textPrimary : AppColor.textTertiary)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .glassControl(.capsule, interactive: false)
        .scaleEffect(isLit ? 1 : 0.94)
    }
}

/// What went well, what to make easier and the next step, under the score.
private struct DayReviewCard: View {
    let review: DayReviewEngine.Review
    /// One icon column, so the three rows' text starts on the same line
    /// whatever each symbol's own width.
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if let glow = review.glow {
                row("Went well", text: glow, systemImage: "sun.max.fill")
            }
            if let compassion = review.compassion {
                row("For tomorrow", text: compassion, systemImage: "leaf.fill")
            } else if let grow = review.grow {
                row("Make it easier", text: grow, systemImage: "arrow.up.forward")
            }
            if let step = review.nextStep {
                row("Next step", text: step, systemImage: "arrow.right.circle.fill")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("day-result-review")
    }

    private func row(_ title: LocalizedStringKey, text: String, systemImage: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Image(systemName: systemImage)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(AppFont.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.textSecondary)
                Text(verbatim: text)
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
