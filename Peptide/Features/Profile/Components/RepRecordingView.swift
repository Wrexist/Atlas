import SwiftUI

/// Settings → Training → Rep recording. Explains the Watch's "Record reps"
/// switch, adds the Rep test routine, and shares the recordings the Watch
/// has sent, so a rep counter can be tuned on real sets.
struct RepRecordingView: View {
    @State private var files: [URL] = []
    @State private var routineAdded = false
    @State private var confirmingDelete = false

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.lg) {
                howItWorks
                testRoutine
                recordings
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.xxxxl)
            .readableContentWidth()
        }
        .pageBackground()
        .navigationTitle("Rep recording")
        .navigationBarTitleDisplayMode(.inline)
        .solidTopScrollEdge()
        .onAppear(perform: reload)
        .confirmationDialog("Delete all recordings?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) {
                RepRecordingStore.deleteAll()
                reload()
            }
        }
    }

    private var howItWorks: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("How it works")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                step(1, "Start a workout and open Winday on your Watch.")
                step(2, "Turn on Record reps at the bottom of the workout page. Keep AirPods connected to the Watch to record head movement too.")
                step(3, "Log every set with the reps you really did. They are the answer key.")
                step(4, "When the workout ends, the Watch sends the recording here. Share it to tune the rep counter.")
                Text("The Watch stays awake for up to an hour at a time. If a workout runs longer, open Winday on the Watch once to keep recording.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text(verbatim: "\(number)")
                .font(AppFont.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.accentPrimary)
                .frame(width: settingsIconColumnWidth)
                .accessibilityHidden(true)
            Text(text)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var testRoutine: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(RoutineTemplate.repTest.name)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(RoutineTemplate.repTest.summary)
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                    Text(exerciseList)
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if routineAdded {
                    Label("Added to your routines", systemImage: "checkmark.circle.fill")
                        .font(AppFont.subheadline.weight(.semibold))
                        .foregroundStyle(AppColor.success)
                        .frame(minHeight: Spacing.minimumHitTarget)
                } else {
                    PrimaryCTAButton(title: "Add Rep test routine", icon: "plus", shape: .rounded, action: addRoutine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var recordings: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Recordings")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(summary)
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                }
                if !files.isEmpty {
                    HStack(spacing: Spacing.md) {
                        ShareLink(items: files) {
                            Label("Share all", systemImage: "square.and.arrow.up")
                        }
                        Spacer(minLength: 0)
                        Button("Delete all", role: .destructive) { confirmingDelete = true }
                    }
                    .font(AppFont.subheadline.weight(.semibold))
                    .frame(minHeight: Spacing.minimumHitTarget)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var exerciseList: String {
        RoutineTemplate.repTest.slots
            .map { ExerciseLibrary.shared.displayName(for: $0.exerciseID) }
            .formatted(.list(type: .and))
    }

    private var summary: String {
        let workouts = RepRecordingStore.workoutCount(in: files)
        guard workouts > 0 else { return String(localized: "None yet. They arrive after a workout with Record reps on.") }
        let size = ByteCountFormatter.string(fromByteCount: Int64(RepRecordingStore.totalBytes(of: files)), countStyle: .file)
        return String(localized: "\(workouts) workouts · \(size)")
    }

    private func reload() {
        if !RoutineStore.shared.hasLoaded { RoutineStore.shared.load() }
        files = RepRecordingStore.files()
        routineAdded = RoutineStore.shared.routines.contains { $0.name == RoutineTemplate.repTest.name }
    }

    private func addRoutine() {
        RoutineStore.shared.create(name: RoutineTemplate.repTest.name, exercises: RoutineTemplate.repTest.makeExercises())
        Haptics.notify(.success)
        routineAdded = true
    }
}
