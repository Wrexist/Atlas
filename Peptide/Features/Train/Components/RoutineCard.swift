import SwiftUI

/// Everything a routine card draws that isn't stored on `Routine` —
/// exercise display names, the derived counts, the muscles it lights. Resolved once
/// by the list against `ExerciseLibrary` and held in state, because
/// `body` runs on every scroll frame and an 873-entry lookup per slot
/// per frame is not free.
struct RoutineSummary: Identifiable, Hashable {
    let routine: Routine
    let exerciseNames: [String]
    let totalSets: Int
    let estimatedMinutes: Int
    /// Every head the routine's exercises work, drawn on the card's body
    /// figure: prime movers orange, assisting muscles blue.
    let highlights: [AnatomicalMuscle: MuscleHighlight]

    var id: UUID { routine.id }

    static func make(routine: Routine, defaultRestSeconds: Int, lookup: (String) -> Exercise?) -> RoutineSummary {
        let resolved = routine.exercises
            .sorted { $0.index < $1.index }
            .compactMap { lookup($0.exerciseID) }
        return RoutineSummary(
            routine: routine,
            exerciseNames: resolved.map(\.displayName),
            totalSets: RoutineSeedEngine.totalSets(in: routine),
            estimatedMinutes: RoutineSeedEngine.estimatedMinutes(for: routine, defaultRestSeconds: defaultRestSeconds),
            highlights: ExerciseAnatomyEngine.highlights(for: resolved)
        )
    }
}

/// One routine in the library.
///
/// Transplanted from the Music playlist row: artwork, title, a metadata
/// line, the first few track names, and a play button that starts the
/// thing without opening it. The mapping —
///
///     artwork  -> the body with the routine's muscles lit
///     title    -> routine.name
///     subtitle -> "5 exercises · 18 sets · ~45 min"
///     tracks   -> first three exercise names
///     play     -> start a workout seeded from this routine
///
/// The row and the play button are siblings rather than nested buttons,
/// so each owns its own hit region.
struct RoutineCard: View {
    let summary: RoutineSummary
    let onOpen: () -> Void
    let onStart: () -> Void

    @State private var startTaps = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var routine: Routine { summary.routine }

    var body: some View {
        GlassCard {
            HStack(spacing: Spacing.md) {
                Button(action: onOpen) {
                    HStack(spacing: Spacing.md) {
                        glyph
                        details
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint("Opens the routine to edit it")

                startButton
            }
        }
    }

    /// Tall enough that a lit shoulder or abs reads at a glance, the side
    /// of the body chosen by where most of the work lands.
    private var glyph: some View {
        ExerciseMuscleThumbnail(highlights: summary.highlights, minimumHeight: Self.figureMinimumHeight)
            .frame(width: Self.figureSize.width, height: Self.figureSize.height)
            .background(AppColor.background)
            .clipShape(RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }

    private static let figureSize = CGSize(width: 60, height: 76)
    /// Keeps head-to-hips in frame, so a shoulder day still reads as a body.
    private static let figureMinimumHeight = 0.45

    private var details: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(routine.name)
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
                .lineLimit(2)

            // The set count and duration are what the card exists to
            // compare, so at accessibility sizes the line wraps rather
            // than truncating them away.
            Text(metaLine)
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)

            if !exerciseLine.isEmpty {
                Text(exerciseLine)
                    .font(AppFont.scaled(11))
                    .foregroundStyle(AppColor.textTertiary)
                    .lineLimit(1)
            }
        }
    }

    /// Start is the point of the card, so it gets the accent fill and a
    /// full 44pt target rather than living behind a context menu.
    private var startButton: some View {
        Button {
            Haptics.impact(.medium)
            startTaps += 1
            onStart()
        } label: {
            // The circle is a fixed 44pt target, so the glyph stops
            // growing at xxxLarge instead of spilling past it.
            Image(systemName: "play.fill")
                .font(AppFont.scaled(16, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(AppColor.onAccent)
                .symbolEffect(.bounce, value: startTaps)
                .frame(width: Spacing.minimumHitTarget, height: Spacing.minimumHitTarget)
                .background(Circle().fill(AppColor.accentFill))
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityLabel("Start \(routine.name)")
        .accessibilityShowsLargeContentViewer()
        .disabled(routine.exercises.isEmpty)
        .opacity(routine.exercises.isEmpty ? 0.4 : 1)
    }

    private var metaLine: String {
        guard !routine.exercises.isEmpty else { return String(localized: "No exercises yet") }
        let line = AttributedString(localized: "^[\(routine.exercises.count) exercise](inflect: true) · ^[\(summary.totalSets) set](inflect: true) · ~\(summary.estimatedMinutes) min")
        return String(line.characters)
    }

    private var exerciseLine: String {
        summary.exerciseNames.prefix(3).joined(separator: ", ")
    }

    private var accessibilityLabel: String {
        var parts = [routine.name, metaLine]
        if !summary.highlights.isEmpty { parts.append(ExerciseMuscleLegend.summary(for: summary.highlights)) }
        return parts.joined(separator: ", ")
    }
}

#Preview("Routine card") {
    ZStack {
        AppColor.background.ignoresSafeArea()
        VStack(spacing: Spacing.md) {
            RoutineCard(
                summary: RoutineSummary(
                    routine: Routine(name: "Push day", exercises: [
                        RoutineExercise(exerciseID: "Barbell_Bench_Press_-_Medium_Grip", index: 0),
                        RoutineExercise(exerciseID: "Standing_Military_Press", index: 1),
                    ]),
                    exerciseNames: ["Barbell Bench Press", "Standing Military Press"],
                    totalSets: 6,
                    estimatedMinutes: 35,
                    highlights: [.pecSternal: .primary, .deltAnterior: .primary, .tricepsLateral: .secondary]
                ),
                onOpen: {},
                onStart: {}
            )
            RoutineCard(
                summary: RoutineSummary(
                    routine: Routine(name: "Empty draft"),
                    exerciseNames: [],
                    totalSets: 0,
                    estimatedMinutes: 0,
                    highlights: [:]
                ),
                onOpen: {},
                onStart: {}
            )
        }
        .padding(Spacing.screenPadding)
    }
    .preferredColorScheme(.dark)
}
