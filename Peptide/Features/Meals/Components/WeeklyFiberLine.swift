import SwiftUI

/// One calm line under today's diary when the last week's fiber ran low,
/// shown on one day and then resting a week. The day only counts as shown
/// once the line has actually scrolled into view.
struct WeeklyFiberLine: View {
    @Environment(DataStore.self) private var dataStore
    /// The user's daily fiber target, which the week is measured against.
    let targetG: Int
    /// The day the line last showed, so it shows once a week.
    @AppStorage("meals.fiberLineShownOn") private var fiberLineShownOn: Double = 0

    var body: some View {
        if isDue, let averageG = lowWeeklyFiber {
            Text("Fiber has averaged \(Int(averageG.rounded())) g a day this week. Vegetables, berries or whole-grain rice move you toward your \(targetG) g.")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onScrollVisibilityChange(threshold: 0.5) { visible in
                    if visible { fiberLineShownOn = Date.now.timeIntervalSinceReferenceDate }
                }
        }
    }

    private var isDue: Bool {
        #if DEBUG
        if MealsFiberFixture.isRequested { return true }
        #endif
        let shownOn = fiberLineShownOn > 0 ? Date(timeIntervalSinceReferenceDate: fiberLineShownOn) : nil
        return MicronutrientEngine.fiberLineDue(shownOn: shownOn, now: .now, calendar: .current)
    }

    /// The fiber average of the seven days before today, when low. Today
    /// is still partial, so it stays out.
    private var lowWeeklyFiber: Double? {
        #if DEBUG
        if let fixture = MealsFiberFixture.weeklyFiberG { return fixture }
        #endif
        let today = Calendar.current.startOfDay(for: .now)
        let week = (1...7).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
        return MicronutrientEngine.lowWeeklyFiber(week.map { dataStore.mealEntries(for: $0) }, threshold: Double(targetG))
    }
}
