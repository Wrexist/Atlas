import SwiftUI

/// Sheet for editing a single peptide's schedule. Used both in the protocol builder
/// (per-peptide override editing) and in the protocol detail view (live editing of an
/// existing protocol).
struct PeptideScheduleSheet: View {
    @Environment(\.dismiss) private var dismiss

    let peptide: Peptide
    let defaultSchedule: ProtocolSchedule
    /// `nil` means "follow the protocol default". Non-nil is a custom override.
    let initialOverride: ProtocolSchedule?
    /// Called with the schedule override — `nil` to clear it (revert to
    /// default) — and the dose, empty when unset. The dose is saved on
    /// its own, so a peptide that follows the default can still have one.
    let onSave: (ProtocolSchedule?, String) -> Void

    @State private var useCustom: Bool
    @State private var selectedDays: Set<Int>
    @State private var timesPerDay: Int
    @State private var dose: String
    @State private var cadenceMode: ScheduleCadenceMode
    @State private var intervalDays: Int
    @State private var intervalAnchor: Date
    @State private var preferredTimes: [String]
    /// The fields as the sheet opened, so a swipe or Cancel can ask
    /// before throwing edits away.
    @State private var initialDraft: Draft

    private struct Draft: Equatable {
        let useCustom: Bool
        let selectedDays: Set<Int>
        let timesPerDay: Int
        let dose: String
        let cadenceMode: ScheduleCadenceMode
        let intervalDays: Int
        let intervalAnchor: Date
        let preferredTimes: [String]
    }

    init(
        peptide: Peptide,
        defaultSchedule: ProtocolSchedule,
        initialOverride: ProtocolSchedule?,
        initialDose: String,
        protocolStart: Date,
        onSave: @escaping (ProtocolSchedule?, String) -> Void
    ) {
        self.peptide = peptide
        self.defaultSchedule = defaultSchedule
        self.initialOverride = initialOverride
        self.onSave = onSave
        let starting = initialOverride ?? defaultSchedule
        _useCustom = State(initialValue: initialOverride != nil)
        _selectedDays = State(initialValue: Set(starting.daysOfWeek))
        _timesPerDay = State(initialValue: starting.timesPerDay)
        _dose = State(initialValue: initialDose)
        _cadenceMode = State(initialValue: starting.isInterval ? .interval : .weekly)
        _intervalDays = State(initialValue: starting.intervalDays ?? 3)
        // A new every-N-days override counts from the protocol's start,
        // or from today once that start has passed, never from the day
        // a future protocol happened to be set up.
        let calendar = Calendar.current
        let firstDay = max(calendar.startOfDay(for: protocolStart), calendar.startOfDay(for: Date()))
        let anchor = starting.intervalAnchor ?? firstDay
        _intervalAnchor = State(initialValue: anchor)
        _preferredTimes = State(initialValue: starting.preferredTimes)
        _initialDraft = State(initialValue: Draft(
            useCustom: initialOverride != nil,
            selectedDays: Set(starting.daysOfWeek),
            timesPerDay: starting.timesPerDay,
            dose: initialDose,
            cadenceMode: starting.isInterval ? .interval : .weekly,
            intervalDays: starting.intervalDays ?? 3,
            intervalAnchor: anchor,
            preferredTimes: starting.preferredTimes
        ))
    }

    private var hasChanges: Bool {
        Draft(
            useCustom: useCustom,
            selectedDays: selectedDays,
            timesPerDay: timesPerDay,
            dose: dose,
            cadenceMode: cadenceMode,
            intervalDays: intervalDays,
            intervalAnchor: intervalAnchor,
            preferredTimes: preferredTimes
        ) != initialDraft
    }

    private var canSave: Bool {
        if !useCustom { return true }
        return cadenceMode == .interval ? intervalDays >= 1 : !selectedDays.isEmpty
    }

    // Pre-filled dose presets were removed to avoid suggesting any specific
    // dose. Users enter their own dose (the one their clinician advised) into
    // the text field; the peptide's reported research range is displayed
    // beside the field for reference only.

    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: Spacing.lg) {
                        peptideHeader

                        doseSection

                        modeToggle

                        if useCustom {
                            GlassCard {
                                VStack(alignment: .leading, spacing: Spacing.lg) {
                                    Label("Custom schedule", systemImage: "calendar.badge.clock")
                                        .font(AppFont.headline)
                                        .foregroundStyle(AppColor.textPrimary)

                                    ScheduleEditor(
                                        selectedDays: $selectedDays,
                                        timesPerDay: $timesPerDay,
                                        cycleLengthWeeks: nil,
                                        cadenceMode: $cadenceMode,
                                        intervalDays: $intervalDays,
                                        preferredTimes: $preferredTimes,
                                        intervalAnchor: intervalAnchor,
                                        dayNames: ScheduleEditor.isoWeekdayNames
                                    )
                                }
                            }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        } else {
                            defaultScheduleSummary
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .padding(.horizontal, Spacing.screenPadding)
                    .padding(.bottom, Spacing.xxxxl)
                    .padding(.top, Spacing.md)
                    .appAnimation(AppAnimation.springSnappy, value: useCustom)
                }
            }
            .navigationTitle(peptide.abbreviation)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges) { dismiss() }
                        .foregroundStyle(AppColor.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .foregroundStyle(canSave ? AppColor.accentPrimary : AppColor.textTertiary)
                        .disabled(!canSave)
                }
            }
            .interactiveDismissDisabled(hasChanges)
        }
    }

    private var peptideHeader: some View {
        GlassCard {
            HStack(spacing: Spacing.md) {
                IconTile(peptide.imageSystemName, size: 40)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(peptide.name)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    if !peptide.dosageRange.isEmpty {
                        Text(peptide.dosageRange)
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }

                Spacer()
            }
        }
    }

    private var modeToggle: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Toggle(isOn: $useCustom) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Custom schedule")
                            .font(AppFont.subheadline)
                            .foregroundStyle(AppColor.textPrimary)
                        Text(useCustom
                             ? "This peptide uses its own days and frequency"
                             : "Follows the protocol default")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                }
                .tint(AppColor.accentPrimary)
            }
        }
    }

    private var defaultScheduleSummary: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Label("Protocol default", systemImage: "calendar")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)

                HStack {
                    // Same label the protocol detail uses for an every-N-days plan.
                    Text(defaultSchedule.isInterval ? "Cadence" : "Days")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                    Spacer()
                    Text(defaultSchedule.daysDescription)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                }

                Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)

                HStack {
                    Text("Times/day")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                    Spacer()
                    Text("\(defaultSchedule.timesPerDay)x")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                }
            }
        }
    }

    private var doseSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Label("Dose", systemImage: "scalemass.fill")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    if !peptide.dosageRange.isEmpty {
                        Text("Range: \(peptide.dosageRange)")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Only point at the range when there is one to point at.
                Text(peptide.dosageRange.isEmpty
                     ? LocalizedStringKey("Enter the dose your clinician advised. Winday does not recommend or calculate doses.")
                     : LocalizedStringKey("Enter the dose your clinician advised. The research range above is reference only — Winday does not recommend or calculate doses."))
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                GlassTextField(placeholder: "e.g., 300 mcg", text: $dose, icon: nil)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        }
    }

    private func save() {
        let trimmedDose = dose.trimmingCharacters(in: .whitespacesAndNewlines)
        if useCustom {
            var times = preferredTimes
            while times.count < timesPerDay {
                times.append(ScheduleEditor.defaultTimeString(for: times.count))
            }
            times = ProtocolSchedule.normalizedTimes(Array(times.prefix(timesPerDay)))

            let schedule = ProtocolSchedule(
                daysOfWeek: cadenceMode == .weekly ? selectedDays.sorted() : [1, 2, 3, 4, 5, 6, 7],
                timesPerDay: times.count,
                preferredTimes: times,
                intervalDays: cadenceMode == .interval ? intervalDays : nil,
                intervalAnchor: cadenceMode == .interval ? intervalAnchor : nil
            )
            onSave(schedule, trimmedDose)
        } else {
            onSave(nil, trimmedDose)
        }
        Haptics.success()
        dismiss()
    }
}

#Preview {
    PeptideScheduleSheet(
        peptide: MockPeptides.bpc157,
        defaultSchedule: ProtocolSchedule(
            daysOfWeek: [1, 2, 3, 4, 5],
            timesPerDay: 1,
            preferredTimes: ["8:00 AM"]
        ),
        initialOverride: nil,
        initialDose: "",
        protocolStart: Date(),
        onSave: { _, _ in }
    )
    .preferredColorScheme(.dark)
}
