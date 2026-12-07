import SwiftUI

/// The coming days side by side, each a slim 24-hour bar with its night
/// and shift, midnight at the top. Tapping one shows it on the ring above.
struct WorkWeekStrip: View {
    struct Entry: Identifiable, Equatable {
        let date: Date
        let day: DayRingEngine.Day
        /// The day differs from the usual week.
        let isChanged: Bool

        var id: Date { date }
    }

    let entries: [Entry]
    @Binding var selected: Date

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(entries) { entry in
                    DayColumn(entry: entry, isSelected: Calendar.current.isDate(entry.date, inSameDayAs: selected)) {
                        Haptics.selection()
                        AppAnimation.with(AppAnimation.springSmooth) { selected = entry.date }
                    }
                    .containerRelativeFrame(.horizontal, count: 7, spacing: Spacing.xs)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
    }
}

private struct DayColumn: View {
    let entry: WorkWeekStrip.Entry
    let isSelected: Bool
    let onTap: () -> Void

    /// Today keeps the accent on its date wherever the selection is.
    private var dayInk: Color {
        if Calendar.current.isDateInToday(entry.date) { return AppColor.accentPrimary }
        return isSelected ? AppColor.textPrimary : AppColor.textSecondary
    }

    /// The same short weekday names as the rest of the app.
    static func weekdayName(_ date: Date) -> String {
        let value = Calendar.current.component(.weekday, from: date)
        return Weekday.allCases.first { $0.calendarWeekdayValue == value }?.shortName ?? ""
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: Spacing.xs) {
                Text(verbatim: Self.weekdayName(entry.date))
                    .font(AppFont.caption2)
                    .foregroundStyle(isSelected ? AppColor.textPrimary : AppColor.textTertiary)
                DayBar(day: entry.day)
                    .frame(width: 10, height: 64)
                Text(verbatim: entry.date.formatted(.dateTime.day()))
                    .font(AppFont.chipText)
                    .monospacedDigit()
                    .foregroundStyle(dayInk)
                Circle()
                    .fill(entry.isChanged ? AppColor.accentPrimary : .clear)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.sm)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                        .fill(AppColor.track)
                        .overlay {
                            RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                                .strokeBorder(AppColor.accentPrimary, lineWidth: 1.5)
                        }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: entry.date.formatted(.dateTime.weekday(.wide).day().month(.wide))))
        .accessibilityValue(WorkScheduleView.summary(entry.day))
        .accessibilityIdentifier("work-strip-day")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One day as a vertical 24-hour bar. An arc that wraps past midnight
/// is cut in two: its evening at the bottom, its morning at the top.
private struct DayBar: View {
    let day: DayRingEngine.Day

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            ZStack(alignment: .top) {
                Capsule().fill(AppColor.track)
                ForEach(pieces, id: \.id) { piece in
                    Rectangle()
                        .fill(piece.kind.color)
                        .frame(height: max(1, height * piece.length))
                        .offset(y: height * piece.start)
                }
            }
            .clipShape(Capsule())
        }
        .accessibilityHidden(true)
    }

    private struct Piece {
        let id: String
        let kind: DayRingEngine.Kind
        let start: Double
        let length: Double
    }

    private var pieces: [Piece] {
        let total = Double(DayRingEngine.dayMinutes)
        return day.arcs.filter { $0.kind != .pause }.flatMap { arc -> [Piece] in
            let end = arc.start + arc.length
            if end <= DayRingEngine.dayMinutes {
                return [Piece(id: arc.kind.rawValue, kind: arc.kind, start: Double(arc.start) / total, length: Double(arc.length) / total)]
            }
            return [
                Piece(id: arc.kind.rawValue, kind: arc.kind, start: Double(arc.start) / total, length: Double(DayRingEngine.dayMinutes - arc.start) / total),
                Piece(id: arc.kind.rawValue + "-wrap", kind: arc.kind, start: 0, length: Double(end - DayRingEngine.dayMinutes) / total),
            ]
        }
    }
}
