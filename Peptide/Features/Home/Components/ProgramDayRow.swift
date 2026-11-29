import SwiftUI

/// One quiet line under Today's greeting: where the training period
/// stands ("Day 23 of 84") and how far weight has moved since day 1.
/// Tapping it opens the start-day sheet.
struct ProgramDayRow: View {
    let status: ProgramDayEngine.Status?
    /// Day 1's weigh-in, photos or waist still missing while they count.
    let dayOneOpen: Bool
    /// Signed kilograms since day 1, nil until there is a later weigh-in.
    let weightChangeKg: Double?
    let unit: MeasurementUnit
    let onTap: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            onTap()
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: icon)
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(dayOneOpen ? AppColor.accentPrimary : AppColor.textSecondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
                if let detail {
                    Text(detail)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                }
                Spacer(minLength: Spacing.xs)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .lineLimit(2)
            .contentShape(Rectangle())
            .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("program-day-row")
    }

    private var icon: String {
        dayOneOpen ? "flag.checkered" : "flag.fill"
    }

    private var title: String {
        switch status {
        case nil:
            return String(localized: "Choose your start day", comment: "Today row before a training period start day is set")
        case .upcoming(let days) where days == 1:
            return String(localized: "Starts tomorrow", comment: "Today row the day before the training period starts")
        case .upcoming(let days):
            return String(localized: "Starts in \(days) days", comment: "Today row before the training period starts. The value is the number of days left.")
        case .running(let day, let length):
            return String(localized: "Day \(day) of \(length)", comment: "Today row during the training period, e.g. Day 23 of 84")
        case .finished(let length):
            return String(localized: "\(length) days done", comment: "Today row after the training period ended. The value is its length in days.")
        }
    }

    private var detail: String? {
        if dayOneOpen {
            return String(localized: "Weigh in, photos and waist", comment: "Today row detail while day 1's measurements are still missing")
        }
        guard let weightChangeKg, case .running = status else { return nil }
        let amount = unit.weightLabel(abs(weightChangeKg), fractionDigits: 1)
        // Signed after rounding, so a change too small to show reads ±0.
        let sign = amount == unit.weightLabel(0, fractionDigits: 1) ? "±" : (weightChangeKg < 0 ? "−" : "+")
        return String(localized: "\(sign)\(amount) since day 1", comment: "Today row detail: weight change since the training period's first day, e.g. −2.1 kg since day 1")
    }
}

#Preview {
    VStack(alignment: .leading, spacing: Spacing.md) {
        ProgramDayRow(status: nil, dayOneOpen: false, weightChangeKg: nil, unit: .metric, onTap: {})
        ProgramDayRow(status: .upcoming(daysUntil: 1), dayOneOpen: true, weightChangeKg: nil, unit: .metric, onTap: {})
        ProgramDayRow(status: .running(day: 23, length: 84), dayOneOpen: false, weightChangeKg: -2.1, unit: .metric, onTap: {})
    }
    .padding(Spacing.screenPadding)
    .background(AppColor.background)
}
