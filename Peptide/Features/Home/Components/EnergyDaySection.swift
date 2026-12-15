import Charts
import SwiftUI

/// Today's energy on the Energy sheet: the curve from waking to now with a
/// dashed run to bedtime, the three numbers that matter (woke with, now,
/// at bedtime), a dip coming and the last coffee that leaves sleep alone,
/// and what moved it, biggest first, each in points.
struct EnergyDaySection: View {
    let day: BodyEnergyEngine.Day
    /// Today's body stress, shown under the curve it drains.
    var stress: StressEngine.Day?
    /// Today's check-in mood, 1–5, to set beside the measured stress.
    var feltMood: Int?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(EnergyDipReminderScheduler.enabledKey) private var remindsBeforeDip = true

    private static let tint = AppColor.ringRecoveryStart

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                figures
                chart
                    .frame(height: 140)
                    // Hour labels stop growing where they stop fitting; the
                    // figures above carry the numbers at larger sizes.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
                if let dip = day.dip {
                    noteRow(Self.dipText(dip), icon: "arrow.down.right")
                }
                if let digesting = day.digesting {
                    noteRow(
                        Text("Still digesting about \(digesting.calories) kcal, until \(digesting.until.formatted(date: .omitted, time: .shortened))"),
                        icon: "fork.knife"
                    )
                }
                if let caffeine = day.caffeineAtBedtime {
                    noteRow(Text("About \(caffeine) mg caffeine left at bedtime can make sleep lighter."), icon: "cup.and.saucer.fill")
                } else if drinksCaffeine, day.forecast != nil {
                    noteRow(lastCupText, icon: "cup.and.saucer.fill")
                }
            }
            .padding(Spacing.md)
            .glanceSurface(cornerRadius: Spacing.cardCornerRadius)
            .accessibilityElement(children: .combine)

            if let stress, stress.isWorthShowing {
                StressDaySection(day: stress, feltMood: feltMood, fightingIllness: day.illness != nil)
            }

            if !day.factors.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    sectionHeader("What moved it today")
                    VStack(spacing: 0) {
                        ForEach(Array(day.factors.enumerated()), id: \.offset) { index, contribution in
                            if index > 0 { Divider().overlay(AppColor.glassBorder) }
                            factorRow(contribution)
                        }
                    }
                    .padding(.horizontal, Spacing.md)
                    .glassSurface(cornerRadius: Spacing.cardCornerRadius)
                }
            }

            SettingsToggleRow(
                icon: "bell",
                title: "Heads-up before a dip",
                subtitle: "Half an hour before, at most once a day",
                isOn: $remindsBeforeDip
            )
            .padding(Spacing.md)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
            .accessibilityIdentifier("energy-dip-reminder")
            .onChange(of: remindsBeforeDip) { _, on in
                if !on { EnergyDipReminderScheduler.cancel() }
            }
        }
        .accessibilityIdentifier("energy-day")
    }

    // MARK: - Figures

    @ViewBuilder
    private var figures: some View {
        let items = figureItems
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                ForEach(items.indices, id: \.self) { figure(items[$0]) }
            }
        } else {
            HStack(alignment: .top, spacing: Spacing.md) {
                ForEach(items.indices, id: \.self) {
                    figure(items[$0]).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var figureItems: [(value: String, label: Text)] {
        var items: [(String, Text)] = [
            ("\(day.start)%", Text("Woke with")),
            ("\(day.now)%", Text("Now")),
        ]
        if let forecast = day.forecast {
            items.append((
                "~\(Int(forecast.value.rounded()))%",
                Text("At \(forecast.date.formatted(date: .omitted, time: .shortened))")
            ))
        }
        return items.map { (value: $0.0, label: $0.1) }
    }

    private func figure(_ item: (value: String, label: Text)) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(item.value)
                .font(AppFont.scaled(20, weight: .medium))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            item.label
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    /// A line under the chart: food still on its way into the blood, a
    /// dip coming, caffeine at bedtime or the last coffee for today.
    private func noteRow(_ text: Text, icon: String) -> some View {
        Label {
            text
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon)
                .font(AppFont.caption2)
                .foregroundStyle(Self.tint)
                .accessibilityHidden(true)
        }
    }

    /// Caffeine moved the day, so the user drinks it.
    private var drinksCaffeine: Bool {
        day.factors.contains { $0.factor == .caffeine }
    }

    private var lastCupText: Text {
        guard let lastCup = day.lastCup else {
            return Text("Another coffee now would still be in you at bedtime.")
        }
        return Text("Last coffee today by \(lastCup.formatted(date: .omitted, time: .shortened)) to sleep well.")
    }

    static func dipText(_ dip: BodyEnergyEngine.Dip) -> Text {
        let time = dip.date.formatted(date: .omitted, time: .shortened)
        switch dip.cause {
        case .sugar: return Text("A dip around \(time) after the fast carbs. A short walk helps more than a snack.")
        case .alcohol: return Text("Drowsy around \(time) from the alcohol.")
        default: return Text("A drowsy spell around \(time) after the big meal. A short walk outside helps.")
        }
    }

    // MARK: - Chart

    private var chart: some View {
        Chart {
            ForEach(Array(day.curve.enumerated()), id: \.offset) { _, reading in
                AreaMark(x: .value("Time", reading.date), y: .value("Energy", reading.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Self.tint.opacity(0.35), Self.tint.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                LineMark(x: .value("Time", reading.date), y: .value("Energy", reading.value), series: .value("Part", "today"))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Self.tint)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            if let last = day.curve.last, !day.ahead.isEmpty {
                ForEach([last] + day.ahead, id: \.date) { reading in
                    LineMark(x: .value("Time", reading.date), y: .value("Energy", reading.value), series: .value("Part", "forecast"))
                        .foregroundStyle(AppColor.textTertiary)
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4]))
                }
            }
            if let last = day.curve.last {
                PointMark(x: .value("Time", last.date), y: .value("Energy", last.value))
                    .foregroundStyle(Self.tint)
                    .symbolSize(60)
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 50, 100]) { value in
                AxisGridLine().foregroundStyle(AppColor.track)
                AxisValueLabel {
                    if let percent = value.as(Int.self) {
                        Text("\(percent)")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.hour())
                    .foregroundStyle(AppColor.textTertiary)
            }
        }
    }

    // MARK: - Factors

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppFont.scaled(11, weight: .semibold))
            .textCase(.uppercase)
            .tracking(1.0)
            .foregroundStyle(AppColor.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func factorRow(_ contribution: BodyEnergyEngine.Contribution) -> some View {
        let charges = contribution.points > 0
        return HStack(spacing: Spacing.md) {
            Image(systemName: Self.icon(contribution.factor))
                .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(charges ? Self.tint : AppColor.textSecondary)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(Self.title(contribution.factor))
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Text(Self.detail(contribution.factor))
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Spacing.sm)
            Text(contribution.points.formatted(.number.sign(strategy: .always())))
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(charges ? Self.tint : AppColor.textPrimary)
                .monospacedDigit()
        }
        .padding(.vertical, Spacing.sm)
        .accessibilityElement(children: .combine)
    }

    private static func icon(_ factor: BodyEnergyEngine.Factor) -> String {
        switch factor {
        case .awake: "clock.fill"
        case .training: "figure.strengthtraining.traditional"
        case .strain: "figure.walk.motion"
        case .stress: "waveform.path.ecg"
        case .rest: "leaf.fill"
        case .nap: "powersleep"
        case .hunger: "hourglass"
        case .food: "fork.knife"
        case .sugar: "chart.line.downtrend.xyaxis"
        case .meal: "takeoutbag.and.cup.and.straw.fill"
        case .hydration: "drop.fill"
        case .caffeine: "cup.and.saucer.fill"
        case .alcohol: "wineglass.fill"
        case .illness: "thermometer.medium"
        case .sleepDebt: "bed.double.fill"
        case .daylight: "sun.max.fill"
        case .rhythm: "clock.arrow.circlepath"
        case .personal: "person.fill.checkmark"
        }
    }

    /// The factor's name, also used by the weekly recap.
    static func title(_ factor: BodyEnergyEngine.Factor) -> String {
        switch factor {
        case .awake: String(localized: "Time awake")
        case .training: String(localized: "Training")
        case .strain: String(localized: "Hard effort")
        case .stress: String(localized: "Stress")
        case .rest: String(localized: "Calm rest")
        case .nap: String(localized: "Nap")
        case .hunger: String(localized: "Hunger")
        case .food: String(localized: "Food absorbed")
        case .sugar: String(localized: "Sugar dip")
        case .meal: String(localized: "After a big meal")
        case .hydration: String(localized: "Little water")
        case .caffeine: String(localized: "Caffeine")
        case .alcohol: String(localized: "Alcohol")
        case .illness: String(localized: "Fighting something off")
        case .sleepDebt: String(localized: "Sleep debt")
        case .daylight: String(localized: "Daylight")
        case .rhythm: String(localized: "Body clock")
        case .personal: String(localized: "Your check-ins")
        }
    }

    private static func detail(_ factor: BodyEnergyEngine.Factor) -> LocalizedStringKey {
        switch factor {
        case .awake: "Every waking hour costs a little."
        case .training: "By effort, from your rating or heart rate. A light or moderate session also leaves a lift for about an hour."
        case .strain: "Hurrying, stairs or carrying outside a workout."
        case .stress: "Times today you sat still with your heart rate above your normal."
        case .rest: "Heart rate near resting slows the drain."
        case .nap: "Sleep after waking recharges."
        case .hunger: "Hours with an empty stomach drain you."
        case .food: "Calories reaching the blood give back what hunger took."
        case .sugar: "Lots of fast carbs can leave you low two to three hours later. Protein, fat and fibre soften it."
        case .meal: "Large and fatty meals make you drowsy for a few hours."
        case .hydration: "Well behind your water goal for the time of day."
        case .caffeine: "A lift that peaks within an hour and halves about every five hours. Smaller if you drink it every day, and without it a daily habit weighs on you."
        case .alcohol: "Drowsy while your body clears it, about a drink an hour or two. After a heavy evening the morning is slower too."
        case .illness: "Resting heart rate, temperature or breathing rose together last night, so you tire faster today."
        case .sleepDebt: "Short nights earlier this week make every hour cost a little more."
        case .daylight: "Time outdoors in daylight keeps you a little more alert for about an hour."
        case .rhythm: "Groggy just after waking, a dip in the early afternoon, a second wind before bed."
        case .personal: "Tuned to how energetic your check-ins say you are at times like this."
        }
    }
}
