import SwiftUI

/// Picks the training period's first day and length, and around that day
/// takes day 1's weigh-in, front photo and waist, the points the period's
/// weight, photos and lifts compare back to. Opened from Today's
/// "Day X of N" row.
struct ProgramStartSheet: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @State private var start = Date()
    @State private var lengthDays = ProgramPlan.defaultLengthDays
    /// The day 1 whose waist was saved; a moved start asks again.
    @State private var waistLoggedDay: String?
    @State private var loaded = false
    @State private var showWeight = false
    @State private var showWaist = false
    @State private var showCamera = false
    @State private var photoFailed = false

    private let calendar = Calendar.current

    private var draft: ProgramPlan {
        ProgramPlan(start: start, lengthDays: lengthDays, waistLoggedDay: waistLoggedDay, updatedAt: Date(), calendar: calendar)
    }

    private var dayOne: ProgramDayEngine.DayOne {
        ProgramDayEngine.dayOne(
            draft,
            weights: dataStore.profile.weightHistory,
            photoFilenames: dataStore.profile.progressPhotoFilenames,
            calendar: calendar
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                header
                startSection
                lengthSection
                if ProgramDayEngine.isDayOneWindow(draft, on: Date(), calendar: calendar) {
                    dayOneSection
                }
                PrimaryCTAButton(title: "Save", icon: "checkmark") { save() }
                    .accessibilityIdentifier("program-start-save")
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.lg)
        }
        .onAppear(perform: load)
        .liquidGlassPresentation(detents: [.medium, .large])
        .sheet(isPresented: $showWeight) {
            LogWeightSheet()
                .environment(dataStore)
                .liquidGlassPresentation()
        }
        .sheet(isPresented: $showWaist) {
            BodyMeasurementEntrySheet(biomarker: .waist, unit: dataStore.profile.bodyMetrics.unit) {
                waistLoggedDay = draft.startDay
                // Ticks the saved plan only when it has this same day 1;
                // a draft with a new start waits for Save.
                if dataStore.profile.program?.startDay == draft.startDay { dataStore.markProgramWaistLogged() }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker(
                onPicked: { image in
                    showCamera = false
                    savePhoto(image)
                },
                onCancel: { showCamera = false },
                cameraDevice: .rear,
                allowsEditing: false
            )
            .ignoresSafeArea()
        }
        .alert("Couldn't save the photo. Try again.", isPresented: $photoFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Start day")
                .font(AppFont.title3)
                .foregroundStyle(AppColor.textPrimary)
            Text("Day 1 is where the count starts. Weight, photos and lifts compare back to it.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var startSection: some View {
        DatePicker("Day 1", selection: $start, displayedComponents: .date)
            .font(AppFont.headline)
            .foregroundStyle(AppColor.textPrimary)
            .tint(AppColor.accentPrimary)
    }

    private var lengthSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Length")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: Spacing.chipSpacing) {
                ForEach(ProgramPlan.lengthChoices, id: \.self) { days in
                    GlassChip("\(days / 7) weeks", isSelected: lengthDays == days) { lengthDays = days }
                }
            }
        }
    }

    private var dayOneSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Day 1")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            dayOneRow("Weigh in", icon: "scalemass.fill", done: dayOne.weighed) { showWeight = true }
            dayOneRow("Front photo", icon: "camera.fill", done: dayOne.photographed) { showCamera = true }
            dayOneRow("Waist", icon: "ruler.fill", done: dayOne.waist) { showWaist = true }
        }
    }

    private func dayOneRow(_ title: LocalizedStringKey, icon: String, done: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: icon)
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .frame(width: Spacing.xxl)
                    .accessibilityHidden(true)
                Text(title)
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                Spacer(minLength: Spacing.xs)
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(AppFont.scaled(20))
                    .foregroundStyle(done ? AppColor.accentPrimary : AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.md)
            .glassControl(.rect(cornerRadius: Spacing.controlCornerRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityValue(done ? Text("Done") : Text("Not done"))
    }

    /// Once: returning from the camera must not undo unsaved edits.
    private func load() {
        guard !loaded else { return }
        loaded = true
        if let plan = dataStore.profile.program {
            start = plan.start(in: calendar)
            lengthDays = plan.lengthDays
            waistLoggedDay = plan.waistLoggedDay
        } else {
            start = ProgramDayEngine.defaultStart(now: Date(), calendar: calendar)
        }
    }

    private func savePhoto(_ image: UIImage) {
        do {
            let filename = try ProgressPhotoStorage.save(image)
            dataStore.addProgressPhotoFilename(filename)
            Haptics.success()
        } catch {
            photoFailed = true
            Haptics.error()
        }
    }

    private func save() {
        Haptics.success()
        dataStore.setProgram(draft)
        dismiss()
    }
}
