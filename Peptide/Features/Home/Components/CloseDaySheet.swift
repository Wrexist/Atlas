import SwiftUI

/// The evening's 30-second close, opened from Today's Now card or the
/// wins card: a one-line look back at today's wins, then tomorrow's workout,
/// tomorrow's prep box and tonight's bedtime, each one row of chips with
/// the likely answer already picked. Closing with the defaults is one tap.
/// Closing swaps the sheet to the day's result when the day has one.
struct CloseDaySheet: View {
    struct Option: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    let closedOn: Date
    /// Routines that can be started, the rotation's next one first.
    let routines: [Option]
    let tomorrowIsTrainingDay: Bool
    /// Fridge boxes still good tomorrow, soonest eat-by first.
    let boxes: [Option]
    let initial: EveningClose?
    /// Tonight's bedtime when no close was made yet: a full night before
    /// tomorrow's shift, else the last one picked.
    let defaultBedtime: Int
    /// Set when a short week moved `defaultBedtime` earlier, for the line
    /// that says why.
    let catchUp: SleepDebtBedtimeEngine.Adjustment?
    /// Tomorrow's work, which the workout, box and bedtime plan around.
    let tomorrowShift: WorkSchedule.Shift?
    /// Tomorrow's wake on tonight's clock when under 11 h lie between
    /// tonight's shift and tomorrow's (see `WorkScheduleEngine.shortRestWake`).
    var shortRestWake: Int?
    /// Home from tonight's shift plus half an hour, when bedtime plans
    /// around work (see `WorkScheduleEngine.earliestBedtime`): no chip
    /// before it, since bed can't come while still at work.
    var earliestBedtime: Int?
    /// Tomorrow in clock order: leaving, meals, the workout, home.
    let tomorrowPlan: [TomorrowPlanEngine.Item]
    /// Today's wins, shown first; none leaves the section out.
    var wins: [WinsEngine.Win] = []
    /// "One good thing today" on its two evenings a week.
    var asksOneGoodThing = false
    /// Scores the closed day from tonight's picks and the answer to "is
    /// the log complete?" (nil when unanswered); nil (a paused or empty
    /// day) closes the sheet as before.
    var dayResult: ((DayReviewEngine.Tomorrow, Bool?) -> DayResultView.Model?)?
    let onSave: (EveningClose) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var dataStore
    /// One icon row height so taller symbols (fork, dumbbell) don't push
    /// their times below the shorter ones.
    @ScaledMetric(relativeTo: .subheadline) private var timelineIconHeight: CGFloat = 22
    @State private var routineID: UUID?
    @State private var showsPause = false
    @State private var isRestDay = false
    @State private var boxID: UUID?
    @State private var bedtime = 0
    @AppStorage(BedtimeReminderScheduler.enabledKey) private var remindsAtBedtime = true
    @AppStorage(UncountedDaysEngine.asksKey) private var asksAboutIncomplete = true
    @AppStorage(CarryOverNote.enabledKey) private var asksForCarryOver = true
    /// "Empty your head": tomorrow morning's first Now row.
    @State private var carryOver = ""
    /// Settled when the sheet opens, so answering doesn't hide the question.
    @State private var asksIfComplete = false
    /// Nil until answered; false when the day is marked incomplete.
    @State private var loggedEverything: Bool?
    /// Habits due and undone when the sheet opened, settled then so a
    /// habit answered here keeps its row.
    @State private var openHabitIDs: [UUID] = []
    /// Of those, the ones "Not today" was on offer for.
    @State private var skippableHabitIDs: Set<UUID> = []
    /// Each open habit's count when the sheet opened, which taking an
    /// answer back puts back.
    @State private var countsBefore: [UUID: Int] = [:]
    /// Kept only when Close the day is tapped, and only if written.
    @State private var goodThing = ""
    /// Set once Close the day is tapped, so a second tap saves nothing.
    @State private var isSaved = false
    /// The day's result, shown in place of the close once it's saved.
    @State private var result: DayResultView.Model?

    /// The bedtime picked when no close has been made yet.
    static let usualBedtime = 23 * 60
    /// 21:00 to 00:30, every half hour: an early shift wants the early ones.
    static let bedtimes = Array(stride(from: 21 * 60, through: 24 * 60 + 30, by: 30))

    /// The usual choices from coming home on, plus the suggested and
    /// last-picked bedtimes, so a very early shift's suggestion (before
    /// 21:00) is offered as is.
    private var bedtimeOptions: [Int] {
        let usual = Self.bedtimes.filter { $0 >= earliestBedtime ?? .min }
        return Array(Set(usual + [defaultBedtime] + [initial?.bedtimeMinute].compactMap { $0 })).sorted()
    }

    var body: some View {
        Group {
            if let result {
                DayResultView(model: result) { dismiss() }
                    .transition(.sectionSwap(forward: true))
            } else {
                closeForm
            }
        }
        // The good-thing field would push tomorrow's plan below a medium
        // sheet's fold, so on its evenings the sheet opens full height; the
        // result takes the full height too.
        .liquidGlassPresentation(detents: asksOneGoodThing || result != nil ? [.large] : [.medium, .large])
    }

    private var closeForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text("Close the day")
                    .font(AppFont.title3)
                    .foregroundStyle(AppColor.textPrimary)
                if !wins.isEmpty || asksOneGoodThing {
                    CloseDayWinsSection(wins: wins, asksOneGoodThing: asksOneGoodThing, goodThing: $goodThing)
                }
                VStack(alignment: .leading, spacing: Spacing.md) {
                    planHeader
                    if !shownPlan.isEmpty {
                        timeline
                    }
                }
                if !openHabits.isEmpty {
                    openHabitsSection
                }
                if asksIfComplete {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        section("Is today's log complete?") { completeChips }
                        Text("If not, today stays out of your calorie estimate.")
                            .font(AppFont.footnote)
                            .foregroundStyle(AppColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                section("Tomorrow's workout") { workoutChips }
                if !boxes.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        section("Tomorrow's prep box") { boxChips }
                        // A box picked for a workday is only eaten if it gets to work.
                        if tomorrowShift != nil, boxID != nil {
                            Text("Pack it tonight or before you leave")
                                .font(AppFont.footnote)
                                .foregroundStyle(AppColor.textSecondary)
                                .accessibilityIdentifier("close-day-pack-box")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.md) {
                    section("Bed tonight", focus: bedtime) { bedtimeChips }
                    if let catchUp, bedtime == catchUp.bedtime {
                        catchUpLine(catchUp)
                    }
                    if let wake = shortRestWake, wake > bedtime {
                        shortRestLine(sleepMinutes: wake - bedtime)
                    }
                    Toggle(isOn: $remindsAtBedtime) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Remind me 30 min before")
                                .font(AppFont.subheadline)
                                .foregroundStyle(AppColor.textPrimary)
                            // Off silences the close reminder as well.
                            Text("Also asks at \(WorkScheduleEngine.clock(CloseDayReminderEngine.minute)) to close a day still open")
                                .font(AppFont.footnote)
                                .foregroundStyle(AppColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(AppColor.accentPrimary)
                    .accessibilityIdentifier("close-day-bedtime-reminder")
                    // Off takes tonight's reminder away at once; either
                    // way the before-bed habits it named ring again on
                    // their own, or fold back into it.
                    .onChange(of: remindsAtBedtime) { _, isOn in
                        if !isOn { BedtimeReminderScheduler.cancel() }
                        Task { await dataStore.rescheduleHabitReminders() }
                    }
                }
                if asksForCarryOver {
                    carryOverField
                }
                pauseRow
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xxl)
            // Past the footer's fade, so the last row rests on solid ground.
            .padding(.bottom, Spacing.xxl)
        }
        // Pinned, so the one-tap close shows at the medium detent too
        // instead of sitting below the fold.
        .pinnedFooter(fadeHeight: Spacing.md) {
            PrimaryCTAButton(title: "Close the day", icon: "checkmark") {
                save()
            }
            .accessibilityIdentifier("close-day-save")
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear(perform: pickDefaults)
        .onChange(of: dataStore.profile.routinePause) { _, _ in restIfTomorrowPaused() }
        .sheet(isPresented: $showsPause) { RoutinePauseSheet(startsTomorrow: true) }
    }

    private var openHabits: [Habit] {
        openHabitIDs.compactMap { id in dataStore.activeHabits.first { $0.id == id } }
    }

    /// Today's habits still open: each gets Done, and "Not today" while
    /// this week's one is unused, so the day closes without a miss.
    private var openHabitsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Habits still open")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(openHabits) { habit in
                openHabitRow(habit)
            }
        }
        // Contain, so the section's identifier doesn't replace the chips'
        // own ones now that no scroll view sits between them.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("close-day-habits")
    }

    private func openHabitRow(_ habit: Habit) -> some View {
        let summary = HabitsService.summary(for: habit, entries: dataStore.profile.habitEntries, on: closedOn)
        let offersSkip = skippableHabitIDs.contains(habit.id)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Label {
                Text(verbatim: habit.name)
            } icon: {
                Image(systemName: habit.iconSymbol)
                    .foregroundStyle(habit.tint)
            }
            .font(AppFont.subheadline)
            .foregroundStyle(AppColor.textPrimary)
            // Side by side while both fit; stacked at large text sizes,
            // where a scrolling row cut "Not today" off at the edge.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.chipSpacing) {
                    habitAnswers(habit, summary: summary, offersSkip: offersSkip)
                }
                VStack(alignment: .leading, spacing: Spacing.chipSpacing) {
                    habitAnswers(habit, summary: summary, offersSkip: offersSkip)
                }
            }
            if !offersSkip {
                Text("Not today is already used this week")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func habitAnswers(_ habit: Habit, summary: HabitsService.Summary, offersSkip: Bool) -> some View {
        GlassChip("Done", icon: "checkmark", isSelected: summary.isCompletedToday) {
            answerDone(habit, wasDone: summary.isCompletedToday)
        }
        .accessibilityIdentifier("close-day-habit-done")
        if offersSkip {
            GlassChip("Not today", icon: "moon.zzz", isSelected: summary.isSkippedToday) {
                answerSkip(habit, wasSkipped: summary.isSkippedToday)
            }
            .accessibilityIdentifier("close-day-habit-skip")
        }
    }

    /// Done marks the day at its full target; a second tap takes it back.
    private func answerDone(_ habit: Habit, wasDone: Bool) {
        AppAnimation.with(AppAnimation.springSnappy) {
            if wasDone {
                restoreCount(habit)
            } else {
                dataStore.completeHabit(habitId: habit.id, on: closedOn)
            }
        }
    }

    /// "Not today" lets the day go, done or not; a second tap takes it back.
    private func answerSkip(_ habit: Habit, wasSkipped: Bool) {
        AppAnimation.with(AppAnimation.springSnappy) {
            restoreCount(habit)
            if !wasSkipped {
                dataStore.skipHabit(habitId: habit.id, on: closedOn)
            }
        }
    }

    private func restoreCount(_ habit: Habit) {
        dataStore.setHabitEntry(habitId: habit.id, date: closedOn, value: countsBefore[habit.id] ?? 0, celebrates: false)
    }

    /// The habits to ask about, read once as the sheet opens.
    private func settleOpenHabits() {
        let entries = dataStore.profile.habitEntries
        let open = HabitSkipEngine.openAtClose(
            habits: dataStore.activeHabits, entries: entries, pausedDayKeys: dataStore.pausedDayKeys, on: closedOn
        )
        openHabitIDs = open.map(\.id)
        skippableHabitIDs = Set(open.filter { HabitSkipEngine.canSkip($0, entries: entries, on: closedOn) }.map(\.id))
        countsBefore = Dictionary(
            open.map { ($0.id, dataStore.habitCount(habitId: $0.id, on: closedOn)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// One line out of the head and onto tomorrow morning's Now card.
    /// Kept on this phone only; never sent anywhere.
    private var carryOverField: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Anything to take into tomorrow?")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            // The app's one text field, so it stands out from the sheet
            // in light mode as every other field does.
            GlassTextField(
                placeholder: "Call the dentist",
                text: $carryOver,
                icon: nil,
                axis: .vertical,
                label: "Anything to take into tomorrow?"
            )
            .font(AppFont.body)
            .lineLimit(1...4)
            .accessibilityIdentifier("close-day-carry-over")
            Text("It's the first thing in Now tomorrow morning.")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A small way out for a sick or travel day ahead: the pause, never
    /// guessed. While one runs, its line ends it.
    @ViewBuilder
    private var pauseRow: some View {
        if let pause = dataStore.activePause {
            PauseStatusLine(pause: pause) { dataStore.endPause() }
        } else {
            Button { showsPause = true } label: {
                Label("Sick or away tomorrow? Pause reminders", systemImage: "pause.circle")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("close-day-pause")
        }
    }

    /// Heads the planning half, below the look back at today.
    private var planHeader: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Decide tonight, and tomorrow starts without choices.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let tomorrowShift {
                Label {
                    Text("Work tomorrow \(WorkScheduleEngine.label(tomorrowShift))", comment: "Close-the-day sheet line naming tomorrow's shift, e.g. Work tomorrow 07:00–16:00")
                } icon: {
                    Image(systemName: "briefcase.fill")
                        .foregroundStyle(AppColor.textSecondary)
                }
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textPrimary)
                .padding(.top, Spacing.xxs)
                .accessibilityIdentifier("close-day-work")
            }
        }
    }

    /// A rest day picked here drops the workout from tomorrow's line.
    private var shownPlan: [TomorrowPlanEngine.Item] {
        isRestDay ? tomorrowPlan.filter { $0.kind != .workout } : tomorrowPlan
    }

    private var timeline: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Spacing.lg) {
                ForEach(shownPlan) { item in
                    VStack(spacing: Spacing.xxs) {
                        Image(systemName: Self.symbol(item.kind))
                            .font(AppFont.subheadline)
                            .foregroundStyle(item.kind == .workout ? AppColor.accentPrimary : AppColor.textSecondary)
                            .frame(height: timelineIconHeight)
                        Text(verbatim: WorkScheduleEngine.clock(item.minute))
                            .font(AppFont.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.textPrimary)
                        Text(Self.title(item.kind))
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .scrollClipDisabled()
        .appAnimation(AppAnimation.settle, value: isRestDay)
        .accessibilityIdentifier("close-day-tomorrow")
    }

    private static func symbol(_ kind: TomorrowPlanEngine.Kind) -> String {
        switch kind {
        case .leave:          "briefcase.fill"
        case .home:           "house.fill"
        case .meal(let meal): meal.icon
        case .workout:        "dumbbell.fill"
        }
    }

    private static func title(_ kind: TomorrowPlanEngine.Kind) -> String {
        switch kind {
        case .leave:          String(localized: "Leave", comment: "Close-the-day timeline: when the user leaves for work tomorrow")
        case .home:           String(localized: "Home", comment: "Close-the-day timeline: when the user is home from work tomorrow")
        case .meal(let meal): meal.displayName
        case .workout:        String(localized: "Workout")
        }
    }

    /// `focus` is the id of the chip to keep in view, so a long row never
    /// hides the current choice off-screen.
    private func section<Chips: View>(_ title: LocalizedStringKey, focus: Int? = nil, @ViewBuilder chips: () -> Chips) -> some View {
        // Built here: ScrollViewReader's closure escapes, `chips` doesn't.
        let row = HStack(spacing: Spacing.chipSpacing) { chips() }
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title)
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    row
                }
                .scrollClipDisabled()
                .onChange(of: focus, initial: true) { _, id in
                    guard let id else { return }
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private var workoutChips: some View {
        if routines.isEmpty {
            GlassChip("Train", icon: "dumbbell.fill", isSelected: !isRestDay) { isRestDay = false }
        }
        ForEach(routines) { routine in
            GlassChip(
                verbatim: routine.name,
                icon: "dumbbell.fill",
                isSelected: !isRestDay && routineID == routine.id
            ) {
                isRestDay = false
                routineID = routine.id
            }
        }
        GlassChip("Rest day", icon: "leaf.fill", isSelected: isRestDay) { isRestDay = true }
    }

    @ViewBuilder
    private var completeChips: some View {
        GlassChip("Yes", isSelected: loggedEverything == true) { answerComplete(true) }
            .background { unansweredFill(loggedEverything != true) }
            .accessibilityIdentifier("close-day-logged-all")
        GlassChip("No, something's missing", isSelected: loggedEverything == false) { answerComplete(false) }
            .background { unansweredFill(loggedEverything != false) }
            .accessibilityIdentifier("close-day-logged-partly")
    }

    /// A neutral fill under an unpicked answer, so the two read as
    /// buttons to tap rather than text before either is picked; a picked
    /// one takes the accent wash like every chip in the sheet.
    @ViewBuilder
    private func unansweredFill(_ shows: Bool) -> some View {
        if shows {
            Capsule(style: .continuous).fill(AppColor.track)
        }
    }

    /// "Something's missing" keeps the day out of the expenditure estimate
    /// and the weekly numbers; "Yes" takes that back.
    private func answerComplete(_ complete: Bool) {
        Haptics.selection()
        loggedEverything = complete
        dataStore.setIncompleteDay(!complete, on: closedOn)
    }

    @ViewBuilder
    private var boxChips: some View {
        ForEach(boxes) { box in
            GlassChip(verbatim: box.name, icon: "shippingbox.fill", isSelected: boxID == box.id) {
                boxID = box.id
            }
        }
        GlassChip("No box", isSelected: boxID == nil) { boxID = nil }
    }

    private var bedtimeChips: some View {
        ForEach(bedtimeOptions, id: \.self) { minute in
            GlassChip(verbatim: Self.label(minute, on: closedOn), isSelected: bedtime == minute) {
                bedtime = minute
            }
            .id(minute)
        }
    }

    private func catchUpLine(_ catchUp: SleepDebtBedtimeEngine.Adjustment) -> some View {
        Text("\(catchUp.minutesEarlier) min earlier: you're \(Int((catchUp.debt / 3600).rounded())) h short on sleep this past week", comment: "Close-the-day line under the bedtime chips when a short week moved the suggestion earlier, e.g. 30 min earlier: you're 3 h short on sleep this past week")
            .font(AppFont.footnote)
            .foregroundStyle(AppColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("close-day-sleep-debt")
    }

    private func shortRestLine(sleepMinutes: Int) -> some View {
        let sleep = Duration.seconds(sleepMinutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        // A glyph marks it as a note about the night, not another choice.
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: "moon.zzz")
                .font(AppFont.footnote)
                .accessibilityHidden(true)
            Text("Short rest between shifts: \(sleep) of sleep possible", comment: "Close-the-day line under the bedtime chips when under 11 hours lie between tonight's shift and tomorrow's, e.g. Short rest between shifts: 6 hr, 20 min of sleep possible")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("close-day-short-rest")
        }
        .font(AppFont.footnote)
        .foregroundStyle(AppColor.textSecondary)
    }

    /// The last close's answers when there is one, else tomorrow's
    /// rotation pick (or rest), the first box and the usual bedtime.
    private func pickDefaults() {
        let marked = dataStore.isIncompleteDay(closedOn)
        loggedEverything = marked ? false : nil
        var asks = marked || UncountedDaysEngine.asksIfComplete(
            caloriesKcal: dataStore.consumption(for: closedOn).caloriesKcal,
            targetKcal: dataStore.nutritionTargets(on: closedOn)?.calories,
            fasting: FastingStore.shared.active != nil
        )
        #if DEBUG
        if DayPlanFixture.isCloseDayRequested { asks = true }
        #endif
        asksIfComplete = asksAboutIncomplete && asks
        settleOpenHabits()
        carryOver = CarryOverNote.written(at: Date()) ?? ""
        goodThing = WinsJournalStore.shared.day(on: closedOn)?.oneGoodThing ?? ""
        let ids = Set(routines.map(\.id))
        if let initial {
            isRestDay = initial.isRestDay
            routineID = initial.routineID.flatMap { ids.contains($0) ? $0 : nil } ?? routines.first?.id
            boxID = initial.boxBatchID.flatMap { id in boxes.contains { $0.id == id } ? id : nil }
            bedtime = initial.bedtimeMinute
        } else {
            isRestDay = !tomorrowIsTrainingDay
            routineID = routines.first?.id
            boxID = boxes.first?.id
            bedtime = defaultBedtime
        }
    }

    /// A pause started from this sheet's own row makes tomorrow rest, as
    /// a paused day is.
    private func restIfTomorrowPaused() {
        let calendar = Calendar.current
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: closedOn)),
              TodayChecklistEngine.isPaused(tomorrow, profile: dataStore.profile, calendar: calendar),
              !InjuryEngine.trainsAround(dataStore.profile.routinePause)
        else { return }
        isRestDay = true
    }

    private func save() {
        guard !isSaved else { return }
        isSaved = true
        if asksForCarryOver {
            CarryOverNote.save(carryOver, writtenAt: Date())
        }
        if asksOneGoodThing {
            WinsJournalStore.shared.setOneGoodThing(goodThing, on: closedOn)
        }
        onSave(EveningClose(
            closedOn: Calendar.current.startOfDay(for: closedOn),
            routineID: isRestDay ? nil : routineID,
            isRestDay: isRestDay,
            boxBatchID: boxID,
            bedtimeMinute: bedtime
        ))
        if let model = dayResult?(tomorrowPicks, loggedEverything) {
            AppAnimation.with(AppAnimation.step) { result = model }
        } else {
            Haptics.success()
            dismiss()
        }
    }

    /// Tonight's picks, for the result's next step.
    private var tomorrowPicks: DayReviewEngine.Tomorrow {
        DayReviewEngine.Tomorrow(
            bedtime: Self.label(bedtime, on: closedOn),
            routineName: isRestDay ? nil : routines.first(where: { $0.id == routineID })?.name,
            isRestDay: isRestDay,
            boxName: boxes.first(where: { $0.id == boxID })?.name
        )
    }

    /// Wall-clock time, set by hour and minute so a daylight-saving
    /// evening reads right.
    static func label(_ minute: Int, on day: Date, calendar: Calendar = .current) -> String {
        let base = minute >= 24 * 60 ? calendar.date(byAdding: .day, value: 1, to: day) ?? day : day
        let wall = minute % (24 * 60)
        let date = calendar.date(bySettingHour: wall / 60, minute: wall % 60, second: 0, of: base) ?? base
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
    }
}
