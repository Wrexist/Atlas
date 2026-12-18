import SwiftUI

/// Second page, in the shape of the system Heart Rate app: a heart beating
/// at the user's resting rate with a ripple on every beat, a live ECG strip
/// in step with it, the number below, and Recovery and HRV as capsules.
/// Without a resting heart rate the heart holds still and the strip is
/// hidden, rather than beating at an invented rate.
struct RecoveryPage: View {
    let vitals: WatchVitalsSnapshot
    @State private var showsDetail = false

    private static let staleOpacity = 0.55

    private enum HeroKind { case restingHeartRate, recovery, hrv }

    private struct Hero {
        let kind: HeroKind
        let label: String
        let value: Int
        let unit: String
        let spoken: String
    }

    /// Resting heart rate leads when there is one, because it's what the
    /// heart is beating at. Otherwise the best metric that is present. A
    /// stale recovery score is left out, as the complication leaves it
    /// out, rather than shown as today's.
    private func hero(stale: Bool) -> Hero? {
        if let rhr = vitals.restingHeartRate {
            return Hero(kind: .restingHeartRate, label: String(localized: "Resting"), value: rhr,
                        unit: String(localized: "BPM"),
                        spoken: String(localized: "Resting heart rate \(rhr) beats per minute"))
        }
        if !stale, let score = vitals.recoveryScore {
            return Hero(kind: .recovery, label: String(localized: "Recovery"), value: score, unit: "%",
                        spoken: String(localized: "Recovery \(score) percent"))
        }
        if let hrv = vitals.hrv {
            return Hero(kind: .hrv, label: String(localized: "HRV"), value: hrv,
                        unit: String(localized: "MS"),
                        spoken: String(localized: "Heart rate variability \(hrv) milliseconds"))
        }
        return nil
    }

    /// Whatever the hero didn't take, as small capsules under the number.
    private func chips(for hero: Hero?, stale: Bool) -> [String] {
        var chips: [String] = []
        if !stale, hero?.kind == .restingHeartRate, let score = vitals.recoveryScore {
            chips.append(String(localized: "Recovery \(WatchFormat.recovery(score))"))
        }
        if hero?.kind != .hrv, let hrv = vitals.hrv {
            chips.append(String(localized: "HRV \(hrv) ms"))
        }
        return chips
    }

    var body: some View {
        // Re-rendered each minute so the age, and whether the readings
        // are too old to pass as today's, keep up with the clock.
        TimelineView(.everyMinute) { context in
            content(stale: vitals.isStale(at: context.date), now: context.date)
        }
        .navigationTitle("Recovery")
        .pageBackground(WatchPalette.heart)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showsDetail = true
                } label: {
                    Image(systemName: "waveform.path.ecg")
                }
                .accessibilityLabel("Recovery details")
            }
        }
        .sheet(isPresented: $showsDetail) {
            RecoveryDetailView(vitals: vitals, stale: vitals.isStale(at: .now))
        }
    }

    /// Old readings lead with their age, at full weight, and the numbers
    /// below are dimmed, so all of them read as last measured rather
    /// than as this morning's.
    private func content(stale: Bool, now: Date) -> some View {
        let hero = self.hero(stale: stale)
        let chips = self.chips(for: hero, stale: stale)
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                PulsingHeart(bpm: vitals.restingHeartRate, size: 50)
                    .frame(maxWidth: .infinity)
                if let bpm = vitals.restingHeartRate {
                    ECGTrace(bpm: bpm)
                        .frame(height: 26)
                        .padding(.bottom, 2)
                }
                if stale {
                    updatedLine
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .entrance(0)
                }

                if let hero {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(hero.label.uppercased())
                            .font(.system(.caption2, design: .rounded, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(.secondary)
                        MetricReadout(value: hero.value, unit: hero.unit,
                                      tint: WatchPalette.heart, accessibilityText: hero.spoken)
                    }
                    .opacity(stale ? Self.staleOpacity : 1)
                    .entrance(0)
                }
                if !chips.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(chips, id: \.self) { chip in
                            Text(chip)
                                .font(.system(.caption2, design: .rounded, weight: .bold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(WatchPalette.heart.opacity(0.18)))
                        }
                    }
                    .opacity(stale ? Self.staleOpacity : 1)
                    .entrance(1)
                }
                // The phone's plan for the day, so a good score here never
                // reads as a go-ahead the phone didn't give.
                if !stale, let plan = Self.planLine(vitals.trainingPlan) {
                    Text(plan)
                        .font(.system(.footnote, design: .rounded, weight: .semibold))
                        .foregroundStyle(WatchPalette.heart)
                        .fixedSize(horizontal: false, vertical: true)
                        .entrance(1)
                }
                // Its own line: three capsules don't fit across a small watch.
                if let stress = vitals.stress, stress.isFresh(at: now) {
                    Label(String(localized: "Stress \(Self.zoneName(stress.zone))"), systemImage: "wind")
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .foregroundStyle(stress.zone == "high" ? WatchPalette.heart : .secondary)
                        .entrance(1)
                }
                NavigationLink {
                    WatchBreathingView()
                } label: {
                    Label("Breathe", systemImage: "wind")
                        .font(.system(.footnote, design: .rounded, weight: .semibold))
                }
                .tint(WatchPalette.heart)
                .padding(.top, 4)
                .entrance(2)
                if !stale {
                    updatedLine
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                        .entrance(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func planLine(_ plan: String?) -> String? {
        guard let plan else { return nil }
        switch plan {
        case WatchVitalsSnapshot.restPlan: return String(localized: "Rest day today")
        case WatchVitalsSnapshot.lighterPlan: return String(localized: "Lighter day today")
        default: return nil
        }
    }

    private static func zoneName(_ zone: String) -> String {
        switch zone {
        case "rest": String(localized: "Rest")
        case "raised": String(localized: "Raised")
        case "high": String(localized: "High")
        default: String(localized: "Calm")
        }
    }

    private var updatedLine: Text {
        Text("Updated \(vitals.measuredAt.formatted(.relative(presentation: .named)))")
    }
}

/// Mirrors the page: a stale score is left out, and the readings that
/// remain lead with their age so they read as last measured.
private struct RecoveryDetailView: View {
    let vitals: WatchVitalsSnapshot
    let stale: Bool

    var body: some View {
        List {
            if stale {
                Text("Updated \(vitals.measuredAt.formatted(.relative(presentation: .named)))")
                    .font(.footnote)
                    .listRowBackground(Color.clear)
            }
            if !stale, let score = vitals.recoveryScore {
                row("Recovery", value: WatchFormat.recovery(score), baseline: nil)
            }
            if let hrv = vitals.hrv {
                row("HRV", value: "\(hrv) ms", baseline: vitals.hrvBaseline.map { "\($0) ms" })
            }
            if let rhr = vitals.restingHeartRate {
                row("Resting heart rate", value: String(localized: "\(rhr) bpm"),
                    baseline: vitals.restingHeartRateBaseline.map { String(localized: "\($0) bpm") })
            }
            if let sleep = vitals.sleep {
                row("Sleep", value: WatchFormat.duration(minutes: sleep.asleepMinutes), baseline: nil)
            }
            Text("Recovery weighs your 3-day HRV and resting heart rate against your 30-day baseline, plus last night's sleep.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
        }
        .navigationTitle("Recovery")
    }

    private func row(_ title: LocalizedStringKey, value: String, baseline: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(value)
                    .monospacedDigit()
                    .foregroundStyle(WatchPalette.heart)
            }
            .font(.system(.body, design: .rounded, weight: .semibold))
            if let baseline {
                Text("30-day average \(baseline)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
