import SwiftUI

/// Top of Today: the one thing to do now, and the two after it as small
/// rows. Every row is its own shortcut. Re-picks every minute, so lunch
/// turns into "Eat something now" at 14:00 without a store change.
struct NowCard: View {
    let input: NowActionEngine.Input
    let onAction: (NowActionEngine.Kind) -> Void
    /// A running pause, shown as one calm line on top that ends it.
    var pause: RoutinePause? = nil
    var onEndPause: () -> Void = {}
    /// Whole days missed before today, offered on top to count as paused;
    /// empty hides the line.
    var missedDays: [Date] = []
    var onCountAsPaused: (RoutinePause.Reason) -> Void = { _ in }
    var onDismissWelcomeBack: () -> Void = {}
    /// Opens the "Why?" sheet for a training row whose tap starts or
    /// builds the workout. Nil hides the button.
    var onWhy: ((NowActionEngine.Kind) -> Void)? = nil
    /// Tomorrow's likely training, under "Nothing left for today"; nil
    /// keeps the usual line.
    var tomorrow: TrainingWhyEngine.Tomorrow? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(
                NowActionEngine.actions(input, minute: minute(at: context.date)),
                at: context.date
            )
        }
    }

    /// The minute the rows are picked at. A screenshot run pins it, so
    /// its rows don't depend on the clock.
    private func minute(at date: Date) -> Int {
        #if DEBUG
        if let pinned = DayPlanFixture.pinnedMinute { return pinned }
        #endif
        return NowActionEngine.minuteOfDay(date)
    }

    @ViewBuilder
    private func content(_ actions: [NowActionEngine.Action], at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let pause {
                PauseStatusLine(pause: pause, onEnd: onEndPause)
                Divider().overlay(AppColor.glassBorder)
            } else if !missedDays.isEmpty {
                WelcomeBackLine(days: missedDays.count, onPause: onCountAsPaused, onDismiss: onDismissWelcomeBack)
                    .transition(.contentAppear)
                Divider().overlay(AppColor.glassBorder)
            }
            if let first = actions.first {
                primaryRow(first, at: date)
                ForEach(Array(actions.dropFirst().enumerated()), id: \.offset) { _, action in
                    Divider()
                        .overlay(AppColor.glassBorder)
                        .padding(.leading, Spacing.minimumHitTarget + Spacing.md)
                    secondaryRow(action, at: date)
                }
            } else {
                doneRow
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .appAnimation(AppAnimation.springSmooth, value: actions)
        // A plain stack hands its identifier down to every row and
        // overrides theirs, so "why-button" would read "today-now-card".
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today-now-card")
    }

    private func primaryRow(_ action: NowActionEngine.Action, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            primaryButton(action, at: date)
            if onWhy != nil, action.kind.hasWhy {
                whyButton(action.kind)
                    .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : Spacing.minimumHitTarget + Spacing.md)
            }
        }
    }

    /// The icon sits above the text at accessibility sizes, so a title
    /// that wraps to several lines keeps the card's full width. A row
    /// that ticks off keeps its tick circle there too, under the text.
    private func primaryButton(_ action: NowActionEngine.Action, at date: Date) -> some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
        return Button {
            Haptics.impact(.light)
            onAction(action.kind)
        } label: {
            layout {
                IconTile(action.kind.systemImage, size: Spacing.minimumHitTarget, silhouette: .circle)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    (action.isDue ? Text("Now") : Text("Next"))
                        .font(AppFont.eyebrow)
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(AppColor.textTertiary)
                    Text(action.kind.title)
                        .font(AppFont.scaled(20, weight: .semibold))
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = action.detail(on: date) {
                        Text(detail)
                            .font(AppFont.subheadline)
                            .foregroundStyle(AppColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !stacked || action.kind.ticksOff {
                    trailingMark(for: action.kind)
                }
            }
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("today-now-primary")
    }

    /// A row whose tap ticks it off ends in the app's open tick circle;
    /// one that opens something ends in a chevron.
    @ViewBuilder
    private func trailingMark(for kind: NowActionEngine.Kind) -> some View {
        if kind.ticksOff {
            Image(systemName: "circle")
                .font(AppFont.scaled(24, weight: .regular, in: min(dynamicTypeSize, .accessibility1)))
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "chevron.right")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
        }
    }

    /// "Why?" sits beside the title, or under it at accessibility sizes
    /// so the title keeps the row's width.
    private func secondaryRow(_ action: NowActionEngine.Action, at date: Date) -> some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
        return layout {
            secondaryButton(action, at: date)
            if onWhy != nil, action.kind.hasWhy {
                whyButton(action.kind)
                    .padding(.leading, stacked ? Spacing.minimumHitTarget + Spacing.md : 0)
            }
        }
    }

    private func secondaryButton(_ action: NowActionEngine.Action, at date: Date) -> some View {
        Button {
            Haptics.impact(.light)
            onAction(action.kind)
        } label: {
            HStack(spacing: Spacing.md) {
                // The glyph sits in a fixed hit-target column, so it stops
                // growing at xxxLarge like IconTile's.
                Image(systemName: action.kind.systemImage)
                    .font(AppFont.scaled(16, weight: .medium, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(width: Spacing.minimumHitTarget)
                    .accessibilityHidden(true)
                Text(action.kind.title)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let time = action.time(on: date) {
                    Text(time)
                        .font(AppFont.footnote)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textTertiary)
                }
            }
            .frame(minHeight: Spacing.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
    }

    /// A quiet text button: the row itself still starts the workout.
    private func whyButton(_ kind: NowActionEngine.Kind) -> some View {
        Button {
            Haptics.selection()
            onWhy?(kind)
        } label: {
            Text("Why?")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
        }
        .buttonStyle(.plain)
        .minimumHitArea()
        .accessibilityLabel(Text("Why: \(kind.title)"))
        .accessibilityIdentifier("why-button")
    }

    private var doneRow: some View {
        HStack(spacing: Spacing.md) {
            IconTile("checkmark", size: Spacing.minimumHitTarget, silhouette: .circle)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Nothing left for today")
                    .font(AppFont.scaled(20, weight: .semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Group {
                    if let tomorrow {
                        Text(tomorrow.line)
                    } else {
                        Text("Everything that was planned is done.")
                    }
                }
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

extension NowActionEngine.Action {
    /// The due action's own detail, or "At 12:30" for a later one.
    func detail(on date: Date, calendar: Calendar = .current) -> String? {
        if let time = time(on: date, calendar: calendar) {
            return String(localized: "At \(time)", comment: "Today Now card — when the next action is planned. The value is a clock time.")
        }
        return kind.detail
    }

    /// A later action's clock time, or nil when it's due, has no time or
    /// is a rest day, which a clock time would read as an appointment.
    /// Set by wall-clock hour and minute, not seconds from midnight,
    /// which read an hour off on a daylight-saving day.
    func time(on date: Date, calendar: Calendar = .current) -> String? {
        guard !isDue, !kind.isRest, let minute,
              let planned = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date)
        else { return nil }
        return planned.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
    }
}

extension TrainingWhyEngine.Tomorrow {
    /// The done row's line on tomorrow's likely training.
    var line: String {
        switch self {
        case .routine(let name):
            String(localized: "Likely tomorrow: \(name).", comment: "Today Now card — under \"Nothing left for today\", tomorrow's likely training. The value is a routine's name or a muscle, e.g. Legs or Quads.")
        case .plan(.lift(let target, _, _)):
            String(localized: "Likely tomorrow: \(target.displayName).", comment: "Today Now card — under \"Nothing left for today\", tomorrow's likely training. The value is a routine's name or a muscle, e.g. Legs or Quads.")
        case .plan(.easyCardio), .plan(.easyRun):
            String(localized: "Likely tomorrow: easy cardio.", comment: "Today Now card — under \"Nothing left for today\", tomorrow's likely training is easy cardio.")
        case .plan(.afterDive):
            String(localized: "Likely tomorrow: rest or an easy walk.", comment: "Today Now card — under \"Nothing left for today\", tomorrow's likely training is rest or a walk.")
        case .plan(.calisthenics):
            String(localized: "Likely tomorrow: calisthenics.", comment: "Today Now card — under \"Nothing left for today\", tomorrow's likely training is a calisthenics session.")
        }
    }
}

extension NowActionEngine.Kind {
    /// A training row whose tap starts or builds the workout, so its
    /// reason sits behind a separate "Why?". The day plan's and a rest or
    /// walk day's own tap already explain it; a calisthenics plan's tap
    /// starts the session.
    var hasWhy: Bool {
        switch self {
        case .workout(_, .illnessRest?): false
        case .workout(let routine, let lighter): routine != nil || lighter != nil
        case .dayPlan(.calisthenics): true
        default: false
        }
    }

    /// A tap checks the row off right here instead of opening a screen.
    var ticksOff: Bool {
        switch self {
        case .carryOver, .supplements, .habit(_, _, false): true
        default: false
        }
    }

    /// Rest or an easy walk: nothing to do at a set time.
    var isRest: Bool {
        switch self {
        case .workout(_, .illnessRest?), .dayPlan(.afterDive): true
        default: false
        }
    }

    var title: String {
        switch self {
        case .resumeWorkout:
            String(localized: "Resume your workout", comment: "Today Now card — a workout is in progress")
        case .breathe:
            String(localized: "Breathe slowly for a minute", comment: "Today Now card — stress has been high for a while")
        case .carryOver(let note):
            note
        case .eatNow:
            String(localized: "Eat something now", comment: "Today Now card — lunch is still unlogged in the afternoon")
        case .beforeLeaving(_?, _):
            String(localized: "Pack your box before you leave", comment: "Today Now card — a prep box to take to a long shift")
        case .beforeLeaving(nil, _):
            String(localized: "Eat before you leave", comment: "Today Now card — eat before leaving for a long shift")
        case .weighIn:
            String(localized: "Weigh in", comment: "Today Now card — log the morning bodyweight")
        case .checkIn:
            String(localized: "Do the check-in", comment: "Today Now card — today's daily check-in")
        case .meal(.breakfast, _, _, _):
            String(localized: "Log breakfast", comment: "Today Now card")
        case .meal(.lunch, _, _, _):
            String(localized: "Log lunch", comment: "Today Now card")
        case .meal:
            String(localized: "Log dinner", comment: "Today Now card")
        case .dose(let name, _):
            String(localized: "Take \(name)", comment: "Today Now card — a scheduled dose. The value is the compound's name.")
        case .workout(_, .illnessRest?), .dayPlan(.afterDive):
            String(localized: "Rest or take an easy walk", comment: "Today Now card — a rest or walk day after two nights of higher overnight readings")
        case .workout(_, _?):
            String(localized: "Plan a short workout", comment: "Today Now card — a lighter day after a late shift, a short night or low energy")
        case .workout(let routine?, _):
            String(localized: "Start \(routine.name)", comment: "Today Now card — start the next routine. The value is the routine's name.")
        case .workout(nil, _):
            String(localized: "Plan today's workout", comment: "Today Now card — a training day with no routine yet")
        case .dayPlan(.lift(let target, _, _)):
            String(localized: "Train \(target.displayName.localizedLowercase)", comment: "Today Now card — today's plan names the muscle to train. The value is a muscle, e.g. chest.")
        case .dayPlan(.easyCardio(let minutes)):
            String(localized: "Easy cardio, \(minutes) min", comment: "Today Now card — today's plan is easy, conversational cardio. The value is minutes.")
        case .dayPlan(.easyRun(let km, _, let unit)):
            String(localized: "Easy run, \(CardioWorkoutEngine.plannedDistanceLabel(km: km, unit: unit) ?? "")", comment: "Today Now card — today's plan is an easy run. The value is a distance, e.g. 8 km.")
        case .dayPlan(.calisthenics(let skill)):
            // The step leads: before the session is due the detail line
            // shows its clock time instead.
            String(localized: "Calisthenics: \(skill.stepName)", comment: "Today Now card — today's plan is a calisthenics session. The value is the step it opens with, e.g. Tuck Front Lever.")
        case .protein(let grams, _, _):
            String(localized: "\(grams) g protein left", comment: "Today Now card — protein still to eat today. The value is grams.")
        case .water:
            String(localized: "Drink a glass of water", comment: "Today Now card")
        case .closeDay:
            String(localized: "Close the day", comment: "Today Now card — the evening's 30-second plan for tomorrow")
        case .bedtime:
            String(localized: "Time to wind down", comment: "Today Now card — tonight's bedtime is near")
        case .deloadAhead:
            String(localized: "Deload week next week", comment: "Train tab note the week before a planned deload")
        case .milestone(let day):
            String(localized: "Day \(day): see how it went (1 min)", comment: "Today Now card — the training period's milestone review. The value is the program day, e.g. 28.")
        case .supplements(_, let names, _) where names.count == 1:
            String(localized: "Take \(names[0])", comment: "Today Now card — a scheduled dose. The value is the compound's name.")
        case .supplements:
            String(localized: "Take your supplements", comment: "Today Now card — several supplements due at this time of day")
        case .habit(_, let name, _), .goal(_, let name, _):
            name
        }
    }

    var detail: String? {
        switch self {
        case .eatNow(let box?), .meal(_, let box?, _, _), .beforeLeaving(let box?, _):
            String(localized: "Prep box: \(box)", comment: "Today Now card — the meal-prep box to eat. The value is the dish name.")
        case .meal(_, nil, _, let food?):
            String(localized: "Use up first: \(food)", comment: "Today Now card — a fridge item going off soon, under Log lunch/dinner. The value is the item's name.")
        case .eatNow(nil):
            String(localized: "Lunch isn't logged yet", comment: "Today Now card — detail under Eat something now")
        case .beforeLeaving(nil, let leave):
            String(localized: "You leave at \(WorkScheduleEngine.clock(leave))", comment: "Today Now card — detail under Eat before you leave. The value is a clock time.")
        case .meal(.breakfast, _, true, _):
            String(localized: "With protein, before your dose", comment: "Today Now card — breakfast ahead of a morning dose")
        case .weighIn(beforeBreakfast: true):
            String(localized: "Before breakfast", comment: "Today Now card — detail under Weigh in")
        case .checkIn:
            String(localized: "20 seconds", comment: "Today Now card — how long the check-in takes")
        case .workout(_, let reason?):
            reason.detail
        case .workout(let routine?, _) where routine.isPlanned:
            String(localized: "You planned it last night", comment: "Today Now card — detail under Start routine when it was picked in the evening close")
        case .workout(_?, _):
            String(localized: "Next in your rotation", comment: "Today Now card — detail under Start routine")
        case .workout(nil, _):
            String(localized: "Built for the time you have", comment: "Today Now card — detail under Plan today's workout")
        case .dayPlan(.lift(_, let setsLeft, false)) where setsLeft > 0:
            String(localized: "Rested, \(setsLeft) sets under this week's target", comment: "Today Now card — why today's plan picked this muscle. The value is hard sets still to do this week.")
        case .dayPlan(.lift):
            String(localized: "Your most rested big muscle", comment: "Today Now card — why today's plan picked this muscle, once its weekly sets are met or in a steep calorie deficit")
        case .dayPlan(.easyCardio):
            String(localized: "Your big muscles are still recovering", comment: "Today Now card — why today's plan is easy cardio")
        case .dayPlan(.afterDive):
            String(localized: "You dived today", comment: "Today Now card — detail under Rest or take an easy walk, after a dive in Health today")
        case .dayPlan(.calisthenics(let skill)):
            String(localized: "\(skill.stepName) · \(CalisthenicsCopy.prescription(skill.prescription))")
        case .dayPlan(.easyRun(_, let pace, .imperial)):
            String(localized: "About \(RunPlanEngine.paceLabel(secondsPerKm: pace, unit: .imperial)) per mile, your easy pace", comment: "Today Now card — detail under Easy run. The value is a running pace in minutes and seconds per mile, e.g. 8:50.")
        case .dayPlan(.easyRun(_, let pace, .metric)):
            String(localized: "About \(RunPlanEngine.paceLabel(secondsPerKm: pace, unit: .metric)) per km, your easy pace", comment: "Today Now card — detail under Easy run. The value is a running pace in minutes and seconds per kilometre, e.g. 5:30.")
        case .closeDay:
            String(localized: "Tomorrow's workout, box and bedtime in 30 seconds", comment: "Today Now card — detail under Close the day")
        case .breathe:
            String(localized: "Your body has been stressed for half an hour while still", comment: "Today Now card — detail under Breathe slowly")
        case .carryOver:
            String(localized: "From last night. Tap when it's done.", comment: "Today Now card — detail under the line the user wrote in last night's close; a tap ticks it off")
        case .bedtime:
            String(localized: "Phone away, lights out soon", comment: "Today Now card — detail under Time to wind down")
        case .deloadAhead(let week):
            String(localized: "Week \(week) of your plan: same workouts with lighter loads and fewer reps, so the next block starts fresh.", comment: "Train tab note the week before a planned deload. The value is the week number.")
        case .milestone:
            String(localized: "A short look back and two questions", comment: "Today Now card — detail under the milestone review row")
        case .supplements(_, let names, _) where names.count > 1:
            names.formatted(.list(type: .and))
        case .goal(_, _, let minutes):
            String(localized: "You have time now. About \(minutes) min.", comment: "Today Now card — detail under a personal goal offered in a free gap of the day. The value is the sitting's length in minutes.")
        case .habit(_, _, false):
            String(localized: "Tap to tick it off for today.", comment: "Habit reminder body — yes/no habits.")
        case .habit(_, _, true):
            String(localized: "Log it in Habits", comment: "Today Now card — detail under a habit with a daily count, which a tap opens Habits to log")
        case .protein(_, let perMeal?, true):
            String(localized: "You trained today. A meal with about \(perMeal) g fits now.", comment: "Today Now card — detail under protein left, after today's workout: the protein left split over the meals still open. The value is grams. Never name a time window.")
        case .protein(_, nil, true):
            String(localized: "You trained today. A protein-rich meal fits now.", comment: "Today Now card — detail under protein left, after today's workout. Never name a time window.")
        case .protein(_, let perMeal?, _):
            String(localized: "About \(perMeal) g at each meal left today", comment: "Today Now card — detail under protein left: the remaining protein split over the meals still open. The value is grams.")
        default:
            nil
        }
    }

    var systemImage: String {
        switch self {
        case .resumeWorkout:            "play.fill"
        case .carryOver:                "note.text"
        case .eatNow:                   "fork.knife"
        case .beforeLeaving(_?, _):     "shippingbox.fill"
        case .beforeLeaving:            "takeoutbag.and.cup.and.straw.fill"
        case .weighIn:                  "scalemass.fill"
        case .checkIn:                  "face.smiling"
        case .meal(.breakfast, _, _, _): "sunrise.fill"
        case .meal(.lunch, _, _, _):     "sun.max.fill"
        case .meal:                     "moon.stars.fill"
        case .dose:                     "pills.fill"
        case .workout(_, .illnessRest?): "figure.walk"
        case .workout(_, _?):           "figure.cooldown"
        case .workout:                  "dumbbell.fill"
        case .dayPlan(.lift):           "dumbbell.fill"
        case .dayPlan(.easyCardio):     "figure.outdoor.cycle"
        case .dayPlan(.easyRun):        "figure.run"
        case .dayPlan(.afterDive):      "water.waves.and.arrow.down"
        case .dayPlan(.calisthenics):   "figure.strengthtraining.functional"
        case .protein:                  "fish.fill"
        case .water:                    "drop.fill"
        case .closeDay:                 "moon.zzz.fill"
        case .breathe:                  "wind"
        case .bedtime:                  "bed.double.fill"
        case .deloadAhead:              "leaf.fill"
        case .milestone:                "flag.checkered"
        case .supplements:              "pills"
        case .habit:                    "checkmark.circle"
        case .goal:                     "target"
        }
    }
}

extension LighterDayEngine.Reason {
    /// The lighter workout's detail on the Now card.
    var detail: String {
        switch self {
        case .lateShift:
            String(localized: "Late shift yesterday: \(LighterDayEngine.sessionMinutes) min, lighter", comment: "Today Now card — detail under Plan a short workout. The value is minutes.")
        case .shortSleep:
            String(localized: "Short night: \(LighterDayEngine.sessionMinutes) min, lighter", comment: "Today Now card — detail under Plan a short workout. The value is minutes.")
        case .lowRecovery:
            String(localized: "Low recovery: \(LighterDayEngine.sessionMinutes) min, lighter", comment: "Today Now card — detail under Plan a short workout, when HRV, resting heart rate or overnight vitals say recovery is low. The value is minutes.")
        case .lowEnergy:
            String(localized: "Low energy today: \(LighterDayEngine.sessionMinutes) min, lighter", comment: "Today Now card — detail under Plan a short workout. The value is minutes.")
        case .highStress:
            String(localized: "Stressful days: \(LighterDayEngine.sessionMinutes) min, usual weights", comment: "Today Now card — detail under Plan a short workout when felt and measured stress have been high for days. The value is minutes.")
        case .illness:
            String(localized: "Higher overnight readings: \(LighterDayEngine.sessionMinutes) min, lighter", comment: "Today Now card — detail under Plan a short workout, when resting heart rate, wrist temperature or breathing rate rose together last night. The value is minutes.")
        case .illnessRest:
            String(localized: "Higher overnight readings two nights in a row", comment: "Today Now card — detail under Rest or take an easy walk")
        }
    }
}
