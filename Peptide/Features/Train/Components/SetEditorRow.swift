import SwiftUI

/// Single-set row inside the active-workout exercise card. Renders
/// the set index, the weight in the user's unit and the reps — a tap on
/// either opens `SetValuePickerSheet`'s wheels — the "previous session"
/// hint when available, and a completion checkbox. A hold shows its
/// seconds instead, with a timer that logs them and checks the set off.
///
/// Set logging optimises for taps-to-completion: prev values are
/// pre-filled by `WorkoutSessionService.addSet`, so the user often
/// just taps the checkmark.
struct SetEditorRow: View {
    @Binding var set: SetEntry
    let previousSet: SetEntry?
    /// The set's position among the working sets, as the focus header
    /// counts them; nil for a warm-up, which is badged "W".
    let displayNumber: Int?
    /// The user's weight unit. `SetEntry.weightKg` is canonical
    /// kilograms, so this row converts on both read and write —
    /// without it an imperial user typing "225" stores 225 kg.
    let unit: MeasurementUnit
    let onDelete: () -> Void
    var focusStyle = false
    var isCurrent = false
    var isPaused = false
    /// The equipment's smallest jump in kilograms, for the picker's
    /// minus and plus buttons; nil where none applies.
    var stepKg: Double?
    /// The exercise's bar, so the picker shows the plates as weight turns.
    var bar: BarKind?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .callout) private var inputHeight: CGFloat = 48
    @ScaledMetric(relativeTo: .callout) private var compactWeightWidth: CGFloat = 60
    @ScaledMetric(relativeTo: .callout) private var compactRepsWidth: CGFloat = 48
    @ScaledMetric(relativeTo: .callout) private var compactInputHeight: CGFloat = Spacing.minimumHitTarget
    @State private var pickerField: SetValuePickerSheet.Field?
    @State private var completionTrigger = 0
    /// When the running hold started; nil while no hold is timed.
    @State private var holdStartedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            let rowLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
                : AnyLayout(HStackLayout(spacing: Spacing.sm))
            rowLayout {
                indexBadge
                if !focusStyle {
                    previousReference.frame(maxWidth: .infinity, alignment: .leading)
                }
                if set.isTimed {
                    secondsField
                    holdButton
                } else {
                    weightField
                    repsField
                }
                completionToggle
            }
            if let holdStartedAt {
                HoldTimerReadout(startedAt: holdStartedAt, targetSeconds: set.heldSeconds, isLarge: focusStyle)
                    .transition(.opacity)
            }
            if focusStyle && (previousSet != nil || set.isWarmup) {
                // Under the weight field's leading edge: the index menu's
                // 44pt target plus the row's gap.
                previousReference
                    .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : Spacing.minimumHitTarget + Spacing.sm)
            }
            if let load = set.measurement?.load, load != .recorded {
                Text(load == .eachPair ? String(localized: "Load per hand · both counted") :
                    (load == .perSide ? String(localized: "Load per side · entered reps counted once") : String(localized: "Combined load")))
                    .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
            }
        }
        .padding(.vertical, Spacing.xs)
        // A logged set reads as done at a glance, not only through its glyph.
        .background {
            RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                .fill(AppColor.success.opacity(set.completed ? 0.10 : 0))
                .padding(.horizontal, -Spacing.xs)
        }
        .appAnimation(AppAnimation.springSnappy, value: set.completed)
        .appAnimation(AppAnimation.quick, value: holdStartedAt == nil)
        .contentShape(Rectangle())
        .onChange(of: set.completed) { _, completed in
            if completed {
                completionTrigger &+= 1
                holdStartedAt = nil
            }
        }
        // A paused workout can't check a set off, so the hold stops with it.
        .onChange(of: isPaused) { _, paused in
            if paused { holdStartedAt = nil }
        }
        .task(id: holdStartedAt) { await signalHoldTarget() }
        .sheet(item: $pickerField) { field in
            if field == .seconds {
                HoldSecondsPickerSheet(set: $set, title: pickerTitle)
            } else {
                SetValuePickerSheet(set: $set, title: pickerTitle, unit: unit, stepKg: stepKg,
                                    bar: bar, previousSet: previousSet, initialField: field)
            }
        }
        // Focus mode has an explicit index menu; the compact row keeps
        // its options on a long press.
        .contextMenu {
            if !focusStyle { setOptions }
        }
    }

    @ViewBuilder
    private var setOptions: some View {
        Button(action: toggleWarmup) {
            Label(set.isWarmup ? "Mark as working set" : "Mark as warm-up",
                  systemImage: set.isWarmup ? "dumbbell" : "flame")
        }
        Toggle(isOn: painFlag) {
            Label("Hurt a joint", systemImage: "bandage")
        }
        Button(role: .destructive, action: onDelete) {
            Label("Delete set", systemImage: "trash")
        }
    }

    /// The set's "Hurt a joint" flag. Cleared back to nil, so an unflagged
    /// set stores what it did before the flag existed.
    private var painFlag: Binding<Bool> {
        Binding(
            get: { set.pain == true },
            set: { hurt in
                var flagged = set
                flagged.pain = hurt ? true : nil
                set = flagged
            }
        )
    }

    @ViewBuilder
    private var indexBadge: some View {
        if focusStyle {
            Menu {
                setOptions
            } label: {
                indexLabel.minimumHitArea()
            }
            .accessibilityLabel(displayNumber.map { Text("Options for set \($0)") } ?? Text("Options for warm-up set"))
            .accessibilityValue(set.pain == true ? Text("Joint pain marked") : Text(verbatim: ""))
        } else {
            indexLabel
        }
    }

    private var indexLabel: some View {
        Group {
            if let displayNumber {
                Text("\(displayNumber)")
            } else {
                Text(String(localized: "set.warmupBadge", defaultValue: "W", comment: "Badge on a warm-up set row"))
            }
        }
            .font(AppFont.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(isCurrent ? AppColor.accentPrimary : AppColor.textPrimary)
            .frame(minWidth: 24, minHeight: 24)
            .background(
                Circle()
                    .fill(AppColor.surfaceSecondary)
            )
            .overlay(
                Circle().stroke(AppColor.glassBorder, lineWidth: 0.5)
            )
            .overlay(alignment: .topTrailing) {
                if set.pain == true {
                    Image(systemName: "bandage.fill")
                        .symbolRenderingMode(.monochrome)
                        .font(AppFont.badge)
                        .foregroundStyle(AppColor.warning)
                        .offset(x: Spacing.sm, y: -Spacing.sm)
                        .accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder
    private var previousReference: some View {
        if set.isWarmup {
            Text("Warm-up")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.streak)
        } else if let prev = previousSet {
            Button {
                fill(from: prev)
            } label: {
                // A previous set with no load reads as reps alone, not "0 × 8".
                Group {
                    if prev.isTimed {
                        Text("\(prev.heldSeconds) sec")
                    } else if prev.weightKg > 0 {
                        Text("\(unit.weightValue(prev.weightKg, fractionDigits: 0...2)) × \(prev.reps)")
                    } else {
                        Text("\(prev.reps) reps")
                    }
                }
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .minimumHitArea()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(previousLabel(prev))
            .accessibilityHint(prev.isTimed ? Text("Fills this set with the same seconds")
                                            : Text("Fills this set with the same weight and reps"))
        } else {
            Text("—")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textTertiary)
        }
    }

    private func previousLabel(_ prev: SetEntry) -> Text {
        if prev.isTimed { return Text("Previous: \(WorkoutClock.spoken(prev.heldSeconds))") }
        return prev.weightKg > 0
            ? Text("Previous: \(unit.weightValue(prev.weightKg, fractionDigits: 0...2)) \(unit.weightSpokenUnit) for ^[\(prev.reps) rep](inflect: true)")
            : Text("Previous: \(prev.reps) reps")
    }

    /// A logged set's numbers step back so the sets still to do lead.
    private var fieldInk: Color {
        self.set.completed ? AppColor.textSecondary : AppColor.textPrimary
    }

    private var weightField: some View {
        Button { openPicker(.weight) } label: {
            HStack(spacing: Spacing.xs) {
                Text(verbatim: unit.weightValue(set.weightKg, fractionDigits: 0...2))
                    .font(AppFont.callout.weight(.semibold))
                    .foregroundStyle(fieldInk)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if focusStyle {
                    Text(unit.weightSuffix).font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                }
            }
            .frame(width: focusStyle ? nil : compactWeightWidth, height: focusStyle ? inputHeight : compactInputHeight)
            .frame(maxWidth: focusStyle ? .infinity : nil)
            .padding(.horizontal, focusStyle ? Spacing.sm : 0)
            .background(fieldShape.fill(fieldFill))
            .overlay(fieldOutline(isEditing: pickerField == .weight))
            .contentShape(fieldShape)
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityIdentifier("workout-weight-\(set.index)")
        .accessibilityLabel(displayNumber.map { Text("Weight for set \($0)") } ?? Text("Weight for warm-up set"))
        .accessibilityValue(Text("\(unit.weightValue(set.weightKg, fractionDigits: 0...2)) \(unit.weightSpokenUnit)"))
        .accessibilityHint(pickerHint)
    }

    private var repsField: some View {
        Button { openPicker(.reps) } label: {
            Text(verbatim: "\(set.reps)")
                .font(AppFont.callout.weight(.semibold))
                .foregroundStyle(fieldInk)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: focusStyle ? nil : compactRepsWidth, height: focusStyle ? inputHeight : compactInputHeight)
                .frame(maxWidth: focusStyle ? .infinity : nil)
                .background(fieldShape.fill(fieldFill))
                .overlay(fieldOutline(isEditing: pickerField == .reps))
                .contentShape(fieldShape)
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityIdentifier("workout-reps-\(set.index)")
        .accessibilityLabel(displayNumber.map { Text("Reps for set \($0)") } ?? Text("Reps for warm-up set"))
        .accessibilityValue(Text("^[\(set.reps) rep](inflect: true)"))
        .accessibilityHint(pickerHint)
    }

    private var secondsField: some View {
        Button { openPicker(.seconds) } label: {
            HStack(spacing: Spacing.xs) {
                Text(verbatim: "\(set.heldSeconds)")
                    .font(AppFont.callout.weight(.semibold))
                    .foregroundStyle(fieldInk)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(HoldSecondsPickerSheet.secondsSuffix).font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
            }
            .frame(width: focusStyle ? nil : compactWeightWidth, height: focusStyle ? inputHeight : compactInputHeight)
            .frame(maxWidth: focusStyle ? .infinity : nil)
            .padding(.horizontal, focusStyle ? Spacing.sm : 0)
            .background(fieldShape.fill(fieldFill))
            .overlay(fieldOutline(isEditing: pickerField == .seconds))
            .contentShape(fieldShape)
        }
        .buttonStyle(ScalePressStyle())
        .disabled(holdStartedAt != nil)
        .accessibilityIdentifier("workout-seconds-\(set.index)")
        .accessibilityLabel(displayNumber.map { Text("Seconds for set \($0)") } ?? Text("Seconds for warm-up set"))
        .accessibilityValue(Text(verbatim: WorkoutClock.spoken(set.heldSeconds)))
        .accessibilityHint(Text("Opens a wheel to set the seconds"))
    }

    /// Starts the hold's count-up; a second tap stops it, writes the
    /// seconds held and checks the set off.
    private var holdButton: some View {
        let isRunning = holdStartedAt != nil
        let isEnabled = !isPaused && !set.completed
        return Button(action: toggleHold) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: isRunning ? "stop.fill" : "play.fill")
                    .accessibilityHidden(true)
                if focusStyle {
                    isRunning ? Text("Stop") : Text("Start")
                }
            }
            .font(AppFont.callout.weight(.semibold))
            .foregroundStyle(isEnabled ? AppColor.accentPrimary : AppColor.textTertiary)
            .frame(width: focusStyle ? nil : compactRepsWidth, height: focusStyle ? inputHeight : compactInputHeight)
            .frame(maxWidth: focusStyle ? .infinity : nil)
            .background(fieldShape.fill(fieldFill))
            .overlay(fieldOutline(isEditing: isRunning))
            .contentShape(fieldShape)
        }
        .buttonStyle(ScalePressStyle())
        .disabled(!isEnabled)
        .accessibilityIdentifier("workout-hold-\(set.index)")
        .accessibilityLabel(isRunning ? Text("Stop hold") : Text("Start hold"))
        .accessibilityHint(isRunning ? Text("Logs the seconds held and checks the set off")
                                     : Text("Counts the seconds you hold"))
    }

    private func toggleHold() {
        guard let start = holdStartedAt else {
            Haptics.impact(.light)
            AppAnimation.with(AppAnimation.quick) { holdStartedAt = Date() }
            return
        }
        let seconds = HoldTimerReadout.elapsedSeconds(since: start, now: Date())
        AppAnimation.with(AppAnimation.quick) { holdStartedAt = nil }
        // A stop within the first second was a mistaken start, not a hold.
        guard seconds > 0 else { return }
        var held = set
        held.measurement?.seconds = Double(seconds)
        held.completed = true
        Haptics.impact(.medium)
        set = held
    }

    /// A light tap, and a spoken line, when the running hold reaches the
    /// set's seconds. Cancelled with the hold.
    private func signalHoldTarget() async {
        guard let start = holdStartedAt, set.heldSeconds > 0 else { return }
        let remaining = Double(set.heldSeconds) - Date().timeIntervalSince(start)
        guard remaining > 0 else { return }
        try? await Task.sleep(for: .seconds(remaining))
        guard !Task.isCancelled else { return }
        Haptics.impact(.light)
        AccessibilityNotification.Announcement(String(localized: "Target reached")).post()
    }

    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: focusStyle ? Spacing.sheetCornerRadius : Spacing.chipCornerRadius, style: .continuous)
    }

    private var fieldFill: Color {
        focusStyle ? AppColor.surfaceSecondary : AppColor.surfaceSecondary.opacity(0.6)
    }

    /// The accent ring marks which value the open picker was opened from.
    private func fieldOutline(isEditing: Bool) -> some View {
        fieldShape.stroke(isEditing ? AppColor.accentPrimary : AppColor.glassBorder, lineWidth: isEditing ? 1 : 0.5)
    }

    private func openPicker(_ field: SetValuePickerSheet.Field) {
        Haptics.selection()
        pickerField = field
    }

    /// At accessibility sizes the picker opens on the keyboard, not the wheels.
    private var pickerHint: Text {
        dynamicTypeSize.isAccessibilitySize
            ? Text("Opens a keypad to type the weight and reps")
            : Text("Opens wheels to drag the weight and reps up or down")
    }

    private var pickerTitle: Text {
        displayNumber.map { Text("Set \($0)") } ?? Text("Warm-up set")
    }

    private var completionToggle: some View {
        Button {
            if !set.completed { Haptics.impact(.medium) }
            else { Haptics.selection() }
            set.completed.toggle()
        } label: {
            Image(systemName: set.completed ? "checkmark.circle.fill" : (focusStyle ? "checkmark.circle" : "circle"))
                // Capped: the frame stays 32pt, and an uncapped glyph at
                // accessibility sizes draws over the fields around it.
                .font(AppFont.scaled(24, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .symbolRenderingMode(.palette)
                .foregroundStyle(
                    set.completed ? AppColor.onAccent : AppColor.textTertiary,
                    // The same green as the row's done wash behind it.
                    set.completed ? AppColor.success : AppColor.textTertiary
                )
                .frame(width: 32, height: 32)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .completionPulse(trigger: completionTrigger, isActive: set.completed)
                .minimumHitArea()
        }
        .buttonStyle(.plain)
        .disabled(isPaused)
        .accessibilityIdentifier("workout-complete-\(set.index)")
        .accessibilityLabel(completionLabel)
        .accessibilityValue(isCurrent ? "Current set" : "")
    }

    private var completionLabel: Text {
        switch (displayNumber, set.completed) {
        case let (number?, true): Text("Set \(number) complete")
        case let (number?, false): Text("Mark set \(number) complete")
        case (nil, true): Text("Warm-up set complete")
        case (nil, false): Text("Mark warm-up set complete")
        }
    }

    /// One write, not two: the parent's binding re-reads a snapshot that
    /// doesn't update until the next render, so a second property write
    /// would overwrite the first.
    private func fill(from previous: SetEntry) {
        guard previous.isTimed ? set.isTimed : previous.supportsRepLogging && !set.isTimed else { return }
        var filled = set
        filled.weightKg = previous.weightKg
        filled.reps = previous.reps
        filled.measurement = previous.measurement
        set = filled
        Haptics.selection()
    }

    private func toggleWarmup() {
        var toggled = set
        toggled.isWarmup.toggle()
        set = toggled
    }
}

/// A running hold, counted up big enough to read from under the bar, with
/// the seconds it aims for. The count turns accent once it gets there.
private struct HoldTimerReadout: View {
    let startedAt: Date
    let targetSeconds: Int
    let isLarge: Bool

    static func elapsedSeconds(since start: Date, now: Date) -> Int {
        let seconds = max(0, now.timeIntervalSince(start))
        return Int(min(seconds, Double(SetEntryLimits.holdSeconds.upperBound)))
    }

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 1)) { context in
            let elapsed = Self.elapsedSeconds(since: startedAt, now: context.date)
            let reached = targetSeconds > 0 && elapsed >= targetSeconds
            VStack(spacing: Spacing.xxs) {
                Text(verbatim: "\(elapsed)")
                    .font(isLarge ? AppFont.statValue : AppFont.statValueSmall)
                    .monospacedDigit()
                    .foregroundStyle(reached ? AppColor.accentPrimary : AppColor.textPrimary)
                if targetSeconds > 0 {
                    Text("Target \(targetSeconds) sec")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.sm)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Hold time"))
            .accessibilityValue(targetSeconds > 0
                ? Text("\(WorkoutClock.spoken(elapsed)) of \(WorkoutClock.spoken(targetSeconds))")
                : Text(verbatim: WorkoutClock.spoken(elapsed)))
        }
    }
}
