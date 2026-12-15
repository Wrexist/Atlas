import SwiftUI

/// One reminder in the Habits list, on the same card as a habit row:
/// icon, title, when it is due and how it repeats, and the check. No
/// streak and no red: a chore that slipped a day is still just a chore.
struct LifeReminderRow: View {
    let reminder: LifeReminder
    let now: Date
    let onComplete: () -> Void
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let checkSize: CGFloat = 28

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Spacing.sm) {
                MilestoneArtwork(
                    symbol: reminder.iconSymbol,
                    tint: AppColor.accentPrimary,
                    size: 32,
                    style: .symbol,
                    playsOnArrival: false
                )
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(reminder.title)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(2)
                    Text(detailLine)
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                        .lineLimit(2)
                        .contentTransition(.numericText())
                }
                .layoutPriority(1)
                Spacer(minLength: Spacing.sm)
                // The check is drawn over this slot as a sibling of the
                // card's button, so its taps don't open the editor.
                Color.clear
                    .frame(width: Self.checkSize, height: Self.checkSize)
            }
            .padding(Spacing.cardPadding)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .overlay(alignment: .trailing) {
            checkButton
                .padding(.trailing, Spacing.cardPadding)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(reminder.title). \(detailLine)."))
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            Button("Mark done", action: onComplete)
        }
    }

    private var detailLine: String {
        LifeReminderFormat.detail(reminder, now: now)
    }

    private var checkButton: some View {
        Button {
            withAnimation(AppAnimation.motionAware(AppAnimation.springSnappy, reduceMotion: reduceMotion)) { onComplete() }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(AppColor.glassBorderActive, lineWidth: 1.5)
                    .frame(width: Self.checkSize, height: Self.checkSize)
                Image(systemName: "checkmark")
                    .font(AppFont.scaled(11, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Circle().inset(by: -(Spacing.minimumHitTarget - Self.checkSize) / 2))
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.9))
        .accessibilityLabel("Mark done")
    }
}

/// The words a reminder's due date and repeat are shown in.
enum LifeReminderFormat {
    /// "Today 18:30 · Every 14 days", "In 3 days", "Overdue 2 days".
    static func detail(_ reminder: LifeReminder, now: Date, calendar: Calendar = .current) -> String {
        [dueLine(reminder, now: now, calendar: calendar), reminder.repeatRule?.displayName]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    static func dueLine(_ reminder: LifeReminder, now: Date, calendar: Calendar = .current) -> String {
        let time = reminder.dueAt.formatted(date: .omitted, time: .shortened)
        switch LifeReminderEngine.status(of: reminder, now: now, calendar: calendar) {
        case .today:
            return String(localized: "Today \(time)")
        case .upcoming(let days) where days == 1:
            return String(localized: "Tomorrow \(time)")
        case .upcoming(let days):
            return String(localized: "In \(days) days")
        case .overdue(let days):
            return String(localized: "Overdue \(days) days")
        }
    }

    /// The editor's read-back: "Today 18:30", "Tomorrow 09:00", or the
    /// weekday and date for anything further out.
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "Today \(time)") }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return String(localized: "Tomorrow \(time)")
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute())
    }
}
