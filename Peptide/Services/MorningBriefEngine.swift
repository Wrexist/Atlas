import Foundation

/// Turns the morning's coaching card into one short paragraph that ties
/// last night to today, the way Bevel's "Good morning" text does: how the
/// night went, what the body says about it, then the advice the card
/// already gives. Built from rules over measured facts only, so it never
/// states a number Health didn't record.
///
/// Pure: the caller hands in last night, the recovery parts and the
/// card's own advice; the engine returns the sentences or nil.
enum MorningBriefEngine {

    struct Input: Equatable, Sendable {
        let now: Date
        /// The most recent night; ignored unless it ended this morning.
        let lastNight: SleepScoreEngine.Night?
        let sleepTargetHours: Double
        let recovery: RecoveryScoreEngine.Components?
        /// The coaching card's own advice, kept as the paragraph's last line.
        let advice: String?
        /// True when that advice says to push (high recovery). A short
        /// night or an off reading then softens it, so the paragraph never
        /// warns and urges in the same breath.
        var advicePushes = false
        /// Drinks and caffeine logged before the night, named only when
        /// the night came out short, restless or with a weak body signal,
        /// and never after a day sleep. Explained, never scored:
        /// alcohol already shows in HRV and resting heart rate.
        var alcohol: [AlcoholEngine.Dose] = []
        var caffeine: [CaffeineEngine.Dose] = []
    }

    /// Something logged the evening before that can explain a worse night.
    enum EveningReason: Equatable, Sendable {
        /// Alcohol still being cleared, or its after-effect, at sleep
        /// onset, by the stress explanation's rule.
        case alcohol
        /// Caffeine after the cut-off Energy gives for the last coffee.
        case lateCaffeine(cutoff: Date)
    }

    /// The paragraph shows from waking until this long after it, and never
    /// past `lastHour`: by lunch last night is old news.
    static let window: TimeInterval = 6 * 3600
    static let lastHour = 13
    /// Waking at this hour or later was a day sleep, after a night shift:
    /// `lastHour` doesn't apply, the paragraph keeps its `window`.
    static let daySleepWakeHour = 11

    /// Within this of the target counts as meeting it: a watch that starts
    /// a night a few minutes late shouldn't turn a full night into a miss.
    static let targetSlack: TimeInterval = 10 * 60

    /// Deep + REM share of time asleep. Adults typically spend 13–23% in
    /// deep and 20–25% in REM, so ~35% and up is a solid night and under
    /// 25% a light one.
    static let solidRestorativeShare = 0.35
    static let lightRestorativeShare = 0.25
    /// Awake share of the night that reads as a broken night.
    static let restlessAwakeShare = 0.10

    /// Recovery parts are 0…1 against the user's own baseline.
    static let strongComponent = 0.75
    static let weakComponent = 0.35

    static func paragraph(_ input: Input, calendar: Calendar = .current) -> String? {
        guard let night = input.lastNight, isMorning(after: night, now: input.now, calendar: calendar) else {
            return nil
        }
        let body = bodySentence(input.recovery)
        let caution = isShort(night, targetHours: input.sleepTargetHours) || (body != nil && body != strongSentence)
        let advice = input.advicePushes && caution
            ? String(localized: "Train as planned, but ease off if it feels heavier than usual.")
            : input.advice
        // The evening sentences say "last night" and "yesterday": a day
        // sleep after a night shift has no evening before it to name.
        let needsExplaining = (caution || isRestless(night)) && !isDaySleep(night, calendar: calendar)
        let evening = needsExplaining ? eveningReasons(night, alcohol: input.alcohol, caffeine: input.caffeine).map(eveningSentence) : []
        let sentences = [sleepSentence(night, targetHours: input.sleepTargetHours),
                         stageSentence(night),
                         body].compactMap { $0 } + evening + [advice].compactMap { $0 }
        return sentences.joined(separator: " ")
    }

    static func isMorning(after night: SleepScoreEngine.Night, now: Date, calendar: Calendar) -> Bool {
        let sinceWake = now.timeIntervalSince(night.end)
        return sinceWake >= 0
            && sinceWake <= window
            && calendar.isDate(night.end, inSameDayAs: now)
            && (calendar.component(.hour, from: now) < lastHour || isDaySleep(night, calendar: calendar))
    }

    static func isDaySleep(_ night: SleepScoreEngine.Night, calendar: Calendar) -> Bool {
        calendar.component(.hour, from: night.end) >= daySleepWakeHour
    }

    // MARK: - Sentences

    /// An hour or more under the sleep goal.
    static func isShort(_ night: SleepScoreEngine.Night, targetHours: Double) -> Bool {
        targetHours > 0 && night.asleep <= targetHours * 3600 - shortNight
    }

    static let shortNight: TimeInterval = 3600

    private static var strongSentence: String {
        String(localized: "HRV is up and resting heart rate is low, strong signs of recovery.")
    }

    static func sleepSentence(_ night: SleepScoreEngine.Night, targetHours: Double) -> String? {
        guard night.asleep > 0, targetHours > 0 else { return nil }
        let target = targetHours * 3600
        let asleep = duration(night.asleep)
        if night.asleep >= target - targetSlack {
            return String(localized: "You hit your sleep goal with \(asleep) asleep.")
        }
        let short = duration(target - night.asleep)
        return String(localized: "You slept \(asleep), \(short) under your goal.")
    }

    /// One line on how the night slept, only when it stands out. A broken
    /// night outranks the stage mix: it explains a short deep share too.
    static func stageSentence(_ night: SleepScoreEngine.Night) -> String? {
        if isRestless(night) {
            return String(localized: "You were awake a fair bit during the night.")
        }
        guard night.hasStages else { return nil }
        let share = (night.deep + night.rem) / night.asleep
        if share >= solidRestorativeShare {
            return String(localized: "Deep and REM sleep were solid.")
        }
        if share < lightRestorativeShare {
            return String(localized: "Deep and REM sleep were on the light side.")
        }
        return nil
    }

    static func isRestless(_ night: SleepScoreEngine.Night) -> Bool {
        let inBed = night.asleep + night.awake
        return inBed > 0 && night.awake / inBed >= restlessAwakeShare
    }

    /// What the evening before `night` logged that can explain it: alcohol
    /// whose stress explanation (`StressEngine.explanations`) still covers
    /// sleep onset, and caffeine after the latest a usual coffee leaves
    /// sleep alone (`CaffeineEngine.lastCup`) with onset as bedtime.
    static func eveningReasons(
        _ night: SleepScoreEngine.Night,
        alcohol: [AlcoholEngine.Dose],
        caffeine: [CaffeineEngine.Dose]
    ) -> [EveningReason] {
        let onset = LateMealSleepEngine.onset(of: night)
        var reasons: [EveningReason] = []
        let drinks = alcohol.filter { $0.date < onset && $0.date >= onset.addingTimeInterval(-StressEngine.alcoholLookback) }
        if StressEngine.explanations(meals: [], alcohol: drinks).contains(where: { $0.interval.contains(onset) }) {
            reasons.append(.alcohol)
        }
        if let cutoff = CaffeineEngine.lastCup([], now: onset.addingTimeInterval(-86_400), bedtime: onset),
           caffeine.contains(where: { $0.date > cutoff && $0.date < onset }) {
            reasons.append(.lateCaffeine(cutoff: cutoff))
        }
        return reasons
    }

    private static func eveningSentence(_ reason: EveningReason) -> String {
        switch reason {
        case .alcohol:
            return String(localized: "You logged alcohol last night.")
        case .lateCaffeine(let cutoff):
            let time = cutoff.formatted(date: .omitted, time: .shortened)
            return String(localized: "You had caffeine after \(time) yesterday.")
        }
    }

    /// The one body signal worth naming. Vitals outside the user's range
    /// come first (they can mean illness), then a weak HRV, then a raised
    /// resting heart rate; good news only when both agree.
    static func bodySentence(_ recovery: RecoveryScoreEngine.Components?) -> String? {
        guard let recovery else { return nil }
        if let metric = recovery.strainSignals.first {
            return vitalSentence(metric)
        }
        if let hrv = recovery.hrv, hrv <= weakComponent {
            return String(localized: "HRV is below your normal, so your body is still recovering.")
        }
        if let rhr = recovery.rhr, rhr <= weakComponent {
            return String(localized: "Resting heart rate is above your normal.")
        }
        if let hrv = recovery.hrv, let rhr = recovery.rhr, hrv >= strongComponent, rhr >= strongComponent {
            return strongSentence
        }
        return nil
    }

    private static func vitalSentence(_ metric: NightlyVitalsEngine.Metric) -> String {
        switch metric {
        case .respiratoryRate: String(localized: "Breathing rate was above your normal overnight, worth watching if it stays up.")
        case .wristTemperature: String(localized: "Wrist temperature was outside your normal overnight, worth watching if it stays that way.")
        case .oxygenSaturation: String(localized: "Blood oxygen was below your normal overnight, worth watching if it stays low.")
        case .breathingDisturbances: String(localized: "Breathing disturbances were above your normal overnight, worth watching if they stay up.")
        case .restingHeartRate: String(localized: "Resting heart rate is above your normal.")
        case .hrv: String(localized: "HRV is below your normal, so your body is still recovering.")
        }
    }

    /// 08:30 after a 6 h 55 min night with a solid stage mix, for the
    /// screenshot capture.
    static func demoMorning(on day: Date, calendar: Calendar = .current) -> (now: Date, night: SleepScoreEngine.Night) {
        let start = calendar.startOfDay(for: day)
        let wake = start.addingTimeInterval(6.5 * 3600)
        let night = SleepScoreEngine.Night(
            start: wake.addingTimeInterval(-7.25 * 3600),
            end: wake,
            deep: 70 * 60,
            core: 230 * 60,
            rem: 115 * 60,
            unspecified: 0,
            awake: 20 * 60
        )
        return (start.addingTimeInterval(8.5 * 3600), night)
    }

    /// "7 h 40 min", "45 min" or "8 h": rounded to five minutes, since the
    /// watch's sleep edges aren't finer than that.
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 300).rounded()) * 5
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return String(localized: "\(rest) min") }
        if rest == 0 { return String(localized: "\(hours) h") }
        return String(localized: "\(hours) h \(rest) min")
    }
}
