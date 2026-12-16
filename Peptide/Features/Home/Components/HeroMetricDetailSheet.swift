import SwiftUI

/// Detail sheet presented when the user taps one of the Today hero-trio
/// Health rings. Same shell for both metrics; the content switches per
/// `kind`. A big focal ring, why the number is worth caring about, and
/// then either what's driving it (Recovery) or how it stood against the
/// target (Sleep).
///
/// Every metric carries one colour — ring, medallion, values — so the
/// sheets read as separate subjects rather than one template filled in
/// twice.
struct HeroMetricDetailSheet: View {
    let kind: HeroMetricKind
    let snapshot: HeroMetricSnapshot
    /// Optional context the sheet uses to fill in per-metric detail
    /// (HealthKit baselines for Recovery / Sleep). All fields are
    /// optional so the sheet degrades gracefully when a metric has no
    /// data.
    let context: Context
    /// Asks for Apple Health access. Called after this sheet has
    /// dismissed, so the system permission sheet can present.
    var onConnectHealth: (() -> Void)?

    struct Context {
        let recoveryComponents: RecoveryScoreEngine.Components?
        let lastSleepHours: Double?
        let sleepTargetHours: Double

        init(
            recoveryComponents: RecoveryScoreEngine.Components? = nil,
            lastSleepHours: Double? = nil,
            sleepTargetHours: Double = RecoveryScoreEngine.defaultSleepTargetHours
        ) {
            self.recoveryComponents = recoveryComponents
            self.lastSleepHours = lastSleepHours
            self.sleepTargetHours = sleepTargetHours
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @Environment(DataStore.self) private var dataStore

    /// Drives the per-signal history sheet a Recovery driver row opens.
    @State private var driverDetail: DriverDetailItem?
    /// The scroll content's height and the bars around it, measured so the
    /// sheet stops where its content does instead of opening full height
    /// over a blank lower half.
    @State private var contentHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 0
    /// Whether the user dragged the sheet up to large.
    @State private var expanded = false
    /// Habits that line up with HRV, read when a Recovery sheet opens.
    @State private var recoveryPatterns: RecoveryDriversEngine.Result?
    /// Two weeks of nights and last night's vitals, read when a Sleep
    /// sheet opens.
    @State private var sleepDetail: SleepDetailEngine.Detail?
    @State private var sleepVitals: NightlyVitalsEngine.Summary?
    /// The explainer opens on its summary; the full why is one tap away.
    @State private var explainerExpanded = false

    private struct DriverDetailItem: Identifiable {
        let biomarker: Biomarker
        var id: Biomarker { biomarker }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    heroBlock
                    if offersHealthConnect {
                        PrimaryCTAButton(title: "Connect Apple Health", icon: "heart.text.square") {
                            connectHealth()
                        }
                    }
                    // Today's numbers first; the long "why" reads as background below.
                    detailContent
                    explainer
                }
                .padding(Spacing.screenPadding)
                .readableContentWidth()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.safeAreaInsets.top + $0.safeAreaInsets.bottom
            } action: { chromeHeight = $0 }
            .background(AppColor.background)
            .navigationTitle(kind.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The standard trailing Done, as on Edit Today and every
                // other read-only sheet.
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    overflowMenu
                }
            }
            .sheet(item: $driverDetail) { item in
                BiomarkerDetailSheet(
                    biomarker: item.biomarker,
                    initialSnapshot: .empty(item.biomarker),
                    historicalFetcher: { await fetchSeries(for: item.biomarker) },
                    unit: dataStore.profile.bodyMetrics.unit
                )
                .environment(dataStore)
                .liquidGlassPresentation()
            }
        }
        .task { await loadRecoveryPatterns() }
        .task { await loadSleepDetail() }
        // Set(_:) rather than a literal: before the first measurement both
        // entries are .large, and a duplicate in a Set literal traps.
        .presentationDetents(Set([fittedDetent, .large]), selection: detentSelection)
    }

    /// A detent the height of the content; large stays on offer, and a
    /// fitted height past the screen (a long Recovery breakdown, an
    /// accessibility text size) is capped at large by the system.
    private var fittedDetent: PresentationDetent {
        contentHeight > 0 ? .height(contentHeight + chromeHeight) : .large
    }

    /// Follows the fitted detent as the content settles, so the sheet
    /// opens on it rather than staying on the large it started at
    /// before the first measurement.
    private var detentSelection: Binding<PresentationDetent> {
        Binding(
            get: { expanded ? .large : fittedDetent },
            set: { expanded = $0 == .large && fittedDetent != .large }
        )
    }

    // MARK: - Overflow

    /// One real action: an overflow that opens to a single disabled item
    /// is worse than no overflow, so both metrics route to the app that
    /// owns their data.
    private var overflowMenu: some View {
        Menu {
            if offersHealthConnect {
                Button(action: connectHealth) {
                    Label("Connect Apple Health", systemImage: "heart.text.square")
                }
            } else {
                Button {
                    if let url = URL(string: "x-apple-health://") { openURL(url) }
                } label: {
                    Label("Open Apple Health", systemImage: "heart.text.square")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .minimumHitArea()
        }
        .accessibilityLabel("More actions")
    }

    /// Recovery and Sleep both need Health; without it the sheet names
    /// the fix, so it offers it too rather than being a dead end.
    private var offersHealthConnect: Bool {
        !snapshot.healthConnected && onConnectHealth != nil
    }

    private func connectHealth() {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: AppAnimation.sheetDismissDelay)
            onConnectHealth?()
        }
    }

    // MARK: - Hero

    /// Ring over its name and lines, on the sheet's centre line: beside
    /// the ring the copy pushed the arc against the left edge (its stroke
    /// sits half outside its frame) and left the right half empty.
    private var heroBlock: some View {
        VStack(spacing: Spacing.md) {
            MetricRing(
                progress: valueForRing.progress,
                diameter: 168,
                strokeWidth: 12,
                gradient: kind.gradient(active: valueForRing.isAvailable),
                appearAnimated: true,
                raised: true
            ) {
                VStack(spacing: Spacing.xxs) {
                    Image(systemName: kind.icon)
                        .font(AppFont.scaled(20, weight: .semibold))
                        .foregroundStyle(ringTint)
                        .accessibilityHidden(true)
                    if valueForRing.isAvailable {
                        Text("\(valueForRing.displayPercent)%")
                            .font(AppFont.scaled(40, weight: .light, relativeTo: .largeTitle))
                            .foregroundStyle(AppColor.textPrimary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    } else {
                        // The value's own light weight: a bold dash read as a
                        // heavy bar, louder than a real number.
                        Text("—")
                            .font(AppFont.scaled(40, weight: .light, relativeTo: .largeTitle))
                            .foregroundStyle(AppColor.textTertiary)
                    }
                }
            }
            // No glow behind the arc. `design-lint`'s `glow` rule names
            // a halo around a stroked ring as the exact construct it
            // exists to stop, and `MetricRing`'s `glow` parameter was
            // deleted rather than defaulted off for the same reason. The
            // ring is the hero here on size and stroke weight instead.

            // The target lives in the stat row below; repeating it here
            // said the same number three times on one screen.
            if let line = supportingLine {
                // Sleep's line is a number ("8.1 h last night"); the
                // others are a sentence and stay quieter.
                Text(line)
                    .font(kind == .sleep ? AppFont.headline : AppFont.subheadline)
                    .foregroundStyle(kind == .sleep ? AppColor.textPrimary : AppColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, Spacing.sm)
        .frame(maxWidth: .infinity)
    }

    /// The metric's single colour, taken off the head of its own ring
    /// gradient so the two can never drift apart.
    private var ringTint: Color {
        kind.gradient(active: true).first ?? AppColor.accentPrimary
    }

    private var valueForRing: HeroMetricValue {
        snapshot.value(for: kind)
    }

    private var supportingLine: String? {
        switch kind {
        case .recovery:
            guard valueForRing.isAvailable else {
                return snapshot.healthConnected
                    ? String(localized: "Not enough recent data — wear your Apple Watch overnight to build a baseline.")
                    : String(localized: "Connect Apple Health to unlock Recovery.")
            }
            guard let day = snapshot.energyDay else {
                return String(localized: "Composite of HRV, last night's sleep, and resting heart rate.")
            }
            return String(localized: "Woke with \(day.start)% after a Recovery of HRV, sleep and resting heart rate.")
        case .sleep:
            guard let hours = context.lastSleepHours, hours > 0 else {
                return String(localized: "No sleep data yet for last night.")
            }
            return String(localized: "\(hours.formatted(.number.precision(.fractionLength(1)))) h last night")
        }
    }

    // MARK: - Explainer

    /// Under the charts, not over them: a one-line summary, with the full
    /// why behind "Read more" for the user who wants it.
    private var explainer: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: kind.explainerIcon)
                .font(AppFont.scaled(20, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(ringTint)
                .frame(width: 48, height: 48)
                .background { Circle().fill(ringTint.opacity(0.18)) }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Why it matters")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(1.0)
                    .foregroundStyle(AppColor.textSecondary)
                // The full text opens with the summary's point, so it
                // takes the summary's place rather than repeating it.
                Text(explainerExpanded ? explainerBody : explainerSummary)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                Button {
                    Haptics.selection()
                    AppAnimation.with(AppAnimation.springSmooth) { explainerExpanded.toggle() }
                } label: {
                    Text(explainerExpanded ? LocalizedStringKey("Show less") : LocalizedStringKey("Read more"))
                }
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(ringTint)
                .minimumHitArea()
                .accessibilityIdentifier("hero-explainer-more")
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The neutral card surface; the metric's colour stays on the
        // medallion so the sheet keeps one accent.
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .contain)
    }

    private var explainerSummary: String {
        switch kind {
        case .recovery:
            return String(localized: "Energy starts at your morning Recovery and drains through the day. Food, caffeine, rest and daylight move it.")
        case .sleep:
            return String(localized: "Sleep is the single biggest lever for recovery, training progress, and how you feel the next day.")
        }
    }

    private var explainerBody: String {
        switch kind {
        case .recovery:
            return String(localized: "Energy starts each morning at your Recovery score: higher HRV, enough sleep and a steady resting heart rate charge it. Through the day it drains with time awake, training, stress while you sit still, hard effort outside workouts, hours on an empty stomach and short nights earlier in the week. Food follows its digestion and what you ate: calories give back what hunger took as they are absorbed, fast carbs like white rice can bring a dip a few hours later, and a big meal brings a drowsy spell. Caffeine lifts it for a few hours, daylight a little, and your body clock adds a dip in the early afternoon. Calm rest slows the drain and a nap gives some back. Once you have checked in for a week, it tunes itself to how your days feel.")
        case .sleep:
            return String(localized: "Sleep is the single biggest lever for recovery, training progress, and how you feel the next day. Most deep sleep comes early in the night and most REM late, so a short night cuts REM first. Deep sleep restores the body, REM the mind. Going to bed and waking at the same times keeps your body clock steady, and a week of short nights adds up to a debt one long night doesn't pay back. Sleep is 40% of the Recovery score your Energy starts from each morning.")
        }
    }

    // MARK: - Per-kind detail

    @ViewBuilder
    private var detailContent: some View {
        switch kind {
        case .recovery:
            if let day = snapshot.energyDay {
                EnergyDaySection(day: day, stress: snapshot.stressDay, feltMood: dataStore.outcome()?.mood)
            }
            recoveryBreakdown
        case .sleep:
            if let sleepDetail {
                SleepDetailSection(
                    detail: sleepDetail,
                    targetHours: context.sleepTargetHours,
                    vitals: sleepVitals,
                    energyFromSleep: energyFromSleep,
                    unit: dataStore.profile.bodyMetrics.unit
                )
                .transition(.contentAppear)
            } else if let hours = context.lastSleepHours, hours > 0 {
                // Three tiles of dashes read as broken; the line under the
                // ring already says there is no data yet.
                sleepTargetTiles
            }
        }
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppFont.scaled(11, weight: .semibold))
            .textCase(.uppercase)
            .tracking(1.0)
            .foregroundStyle(AppColor.textSecondary)
    }

    // MARK: - Recovery breakdown

    private var recoveryBreakdown: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionHeader("What charged you this morning")

            if let components = context.recoveryComponents {
                driverRow(.hrv, value: components.hrv)
                driverRow(.sleep, value: components.sleep)
                driverRow(.rhr, value: components.rhr)
                if !components.strainSignals.isEmpty {
                    strainRow(components.strainSignals)
                }
                if let recoveryPatterns {
                    RecoveryPatternsSection(result: recoveryPatterns)
                        .transition(.contentAppear)
                }
                if let tip = recoveryTip(for: components) {
                    tipCard(tip)
                }
            } else {
                Text(snapshot.healthConnected
                     ? "Not enough recent data — wear your Apple Watch overnight to build a baseline."
                     : "Connect Apple Health and wear your Apple Watch to start tracking these signals.")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .padding(.vertical, Spacing.sm)
            }
        }
    }

    /// The three signals `RecoveryScoreEngine` composes. Each opens the
    /// 90-day history for it. Only the icon carries the signal's colour —
    /// the same one the Biology tab uses — while values and bars stay ink,
    /// so the sheet's one accent is still the metric's own ring.
    private enum RecoveryDriver {
        case hrv, sleep, rhr

        func label(sleepTargetHours: Double) -> LocalizedStringKey {
            switch self {
            case .hrv:   "HRV vs baseline"
            case .sleep: "Sleep vs \(sleepTargetHours.formatted(.number.precision(.fractionLength(0...1)))) h target"
            case .rhr:   "Resting HR vs baseline"
            }
        }

        var icon: String {
            switch self {
            case .hrv:   "waveform.path.ecg"
            case .sleep: "bed.double.fill"
            case .rhr:   "heart.fill"
            }
        }

        var tint: Color {
            switch self {
            case .hrv:   AppColor.metricHRV
            case .sleep: AppColor.metricSleep
            case .rhr:   AppColor.metricHeartRate
            }
        }

        var biomarker: Biomarker {
            switch self {
            case .hrv:   .hrvBaseline
            case .sleep: .sleepBaseline
            case .rhr:   .rhrBaseline
            }
        }
    }

    private func driverRow(_ driver: RecoveryDriver, value: Double?) -> some View {
        Button {
            Haptics.impact(.light)
            driverDetail = DriverDetailItem(biomarker: driver.biomarker)
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: driver.icon)
                    .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(driver.tint)
                    .frame(width: 40, height: 40)
                    .background { Circle().fill(driver.tint.opacity(0.18)) }

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(driver.label(sleepTargetHours: context.sleepTargetHours))
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                        .font(AppFont.caption2)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColor.textSecondary)
                        .monospacedDigit()
                }

                Spacer(minLength: Spacing.sm)

                if let value {
                    GlassProgressBar(
                        progress: value,
                        height: 4,
                        gradient: [AppColor.textPrimary.opacity(0.6), AppColor.textPrimary]
                    )
                    .frame(width: 80)
                }

                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
            }
            .padding(Spacing.md)
            .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
    }

    /// Overnight vitals outside the user's range, and what they took off
    /// the score. Not a button: Biology's Last night card is their home.
    private func strainRow(_ signals: [NightlyVitalsEngine.Metric]) -> some View {
        let penalty = min(RecoveryScoreEngine.maxStrainPenalty, RecoveryScoreEngine.strainPenaltyPerSignal * Double(signals.count))
        return HStack(spacing: Spacing.md) {
            Image(systemName: "lungs.fill")
                .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(AppColor.warning)
                .frame(width: 40, height: 40)
                .background { Circle().fill(AppColor.warning.opacity(0.18)) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Overnight vitals")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("\(signals.map(\.name).formatted(.list(type: .and))) outside your range")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Spacing.sm)
            Text("−\(Int((penalty * 100).rounded()))%")
                .font(AppFont.caption2)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textSecondary)
                .monospacedDigit()
        }
        .padding(Spacing.md)
        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
        .accessibilityElement(children: .combine)
    }

    /// Names the weakest of the three signals rather than offering
    /// generic advice — the score is a composite, so the only useful tip
    /// is which part of it to go work on.
    private func recoveryTip(for components: RecoveryScoreEngine.Components) -> LocalizedStringKey? {
        var scored: [(driver: RecoveryDriver, value: Double)] = []
        if let hrv = components.hrv { scored.append((.hrv, hrv)) }
        if let sleep = components.sleep { scored.append((.sleep, sleep)) }
        if let rhr = components.rhr { scored.append((.rhr, rhr)) }

        guard let weakest = scored.min(by: { $0.value < $1.value }) else { return nil }
        // Everything already at or near ceiling — congratulate rather
        // than manufacture a deficiency.
        guard weakest.value < 0.85 else {
            return "All three signals are near your baseline. Keep doing what you're doing."
        }
        switch weakest.driver {
        case .hrv:
            return "HRV is the signal holding your score back. It responds to stress load and alcohol faster than anything else here."
        case .sleep:
            return "Sleep is the signal holding your score back. An earlier bedtime moves this number faster than anything else you can do today."
        case .rhr:
            return "Resting heart rate is the signal holding your score back. It climbs with heat, illness, and hard training days."
        }
    }

    private func tipCard(_ tip: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: "sparkles")
                .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(ringTint)
                .frame(width: 40, height: 40)
                .background { Circle().fill(ringTint.opacity(0.18)) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Tip")
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
                Text(tip)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
        .padding(.top, Spacing.sm)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Sleep detail

    /// Sleep's points in the Energy the user woke with. Only when all three
    /// Recovery signals are in, so sleep's weight is its own rather than a
    /// share of the others' redistributed.
    private var energyFromSleep: (points: Int, start: Int)? {
        guard let components = context.recoveryComponents,
              let sleep = components.sleep, components.hrv != nil, components.rhr != nil,
              let start = snapshot.energyDay?.start
        else { return nil }
        let penalty = min(
            RecoveryScoreEngine.maxStrainPenalty,
            RecoveryScoreEngine.strainPenaltyPerSignal * Double(components.strainSignals.count)
        )
        let points = Int((sleep * RecoveryScoreEngine.sleepWeight * (1 - penalty) * 100).rounded())
        return (points, start)
    }

    /// Without Health nights to chart: the target and the gap to it.
    private var sleepTargetTiles: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionHeader("Last night")

            // The ring and the line under it already give the hours and
            // the share of target, so this row adds only what they don't:
            // the target itself and the gap to it.
            HStack(spacing: Spacing.md) {
                sleepStat(
                    icon: "target",
                    label: "Target",
                    value: "\(context.sleepTargetHours.formatted(.number.precision(.fractionLength(0...1)))) h"
                )
                if let gap = sleepGapHours {
                    sleepStat(
                        icon: gap < 0 ? "arrow.down" : "arrow.up",
                        label: gap < 0 ? "Short of target" : "Over target",
                        value: "\(abs(gap).formatted(.number.precision(.fractionLength(1)))) h"
                    )
                }
            }
        }
    }

    /// Last night's hours minus the target, rounded to the tenth the stat
    /// shows; negative when short. `nil` when there is no night or the gap
    /// rounds to zero, so a night within three minutes of the target never
    /// reads "Short of target 0.0 h".
    private var sleepGapHours: Double? {
        guard let hours = context.lastSleepHours else { return nil }
        let gap = ((hours - context.sleepTargetHours) * 10).rounded() / 10
        return gap == 0 ? nil : gap
    }

    private func sleepStat(icon: String, label: LocalizedStringKey, value: String) -> some View {
        VStack(spacing: Spacing.xs) {
            Image(systemName: icon)
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(ringTint)
                .accessibilityHidden(true)
            Text(value)
                .font(AppFont.scaled(20, weight: .medium))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, Spacing.lg)
        .frame(maxWidth: .infinity)
        // They sit straight on the sheet beside the explainer, so they
        // take its card surface; the inset well is for rows inside a card.
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    // MARK: - Helpers

    /// The screenshot simulator has no Apple Watch nights, so the capture
    /// shows the demo patterns, as the rings above it show demo scores.
    private func loadRecoveryPatterns() async {
        guard kind == .recovery, snapshot.healthConnected else { return }
        let patterns = ScreenshotMode.shared.isEnabled
            ? RecoveryPatternsSection.demoResult
            : await RecoveryPatternsSection.load(meals: dataStore.profile.mealHistory, workSchedule: dataStore.profile.workSchedule)
        AppAnimation.with(AppAnimation.springSmooth) { recoveryPatterns = patterns }
    }

    /// The screenshot simulator has no Apple Watch nights, so the capture
    /// charts demo nights ending in the hours the ring above shows.
    private func loadSleepDetail() async {
        guard kind == .sleep, snapshot.healthConnected else { return }
        let target = context.sleepTargetHours
        let detail: SleepDetailEngine.Detail?
        let vitals: NightlyVitalsEngine.Summary?
        if ScreenshotMode.shared.isEnabled {
            let nights = SleepDetailEngine.demoNights(lastNightHours: context.lastSleepHours ?? 7, now: .now, calendar: .current)
            detail = SleepDetailEngine.detail(nights: nights, targetHours: target, now: .now, calendar: .current)
            vitals = NightlyVitalsSection.demoSummary
        } else {
            async let segments = HealthKitService.shared.sleepSegments(nights: SleepDetailEngine.chartDays)
            async let nightly = HealthKitService.shared.nightlyVitals()
            let nights = SleepScoreEngine.nights(from: await segments, calendar: .current)
            detail = SleepDetailEngine.detail(nights: nights, targetHours: target, now: .now, calendar: .current)
            vitals = await nightly
        }
        AppAnimation.with(AppAnimation.springSmooth) {
            sleepDetail = detail
            sleepVitals = vitals?.isLastNight == true ? vitals : nil
        }
    }

    /// 90-day series for a driver's biomarker, on the same path the
    /// Biology tab uses so both surfaces show the identical history.
    private func fetchSeries(for biomarker: Biomarker) async -> BiomarkerSnapshot? {
        let latestLab = dataStore.latestLabSummaries
            .max(by: { $0.latest.date < $1.latest.date })?
            .latest
        let snapshots = await BiomarkerSeriesService.snapshots(
            for: [biomarker],
            weightHistory: dataStore.profile.weightHistory,
            latestLab: latestLab,
            days: BiomarkerSeriesService.detailWindowDays,
            unit: dataStore.profile.bodyMetrics.unit
        )
        return snapshots.first
    }
}
