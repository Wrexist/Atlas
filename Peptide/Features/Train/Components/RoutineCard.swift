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
    /// Every head the routine's exercises work, prime movers and
    /// assisting muscles; the card's figure lights the prime movers.
    let highlights: [AnatomicalMuscle: MuscleHighlight]
    let side: ExerciseAnatomyEngine.Side

    var id: UUID { routine.id }

    static func make(routine: Routine, defaultRestSeconds: Int, lookup: (String) -> Exercise?) -> RoutineSummary {
        let slots = routine.exercises
            .sorted { $0.index < $1.index }
            .compactMap { slot in lookup(slot.exerciseID).map { (exercise: $0, sets: max(slot.targetSets, 1)) } }
        let resolved = slots.map(\.exercise)
        return RoutineSummary(
            routine: routine,
            exerciseNames: resolved.map(\.displayName),
            totalSets: RoutineSeedEngine.totalSets(in: routine),
            estimatedMinutes: RoutineSeedEngine.estimatedMinutes(for: routine, defaultRestSeconds: defaultRestSeconds),
            highlights: ExerciseAnatomyEngine.highlights(for: resolved),
            side: ExerciseAnatomyEngine.preferredSide(forRoutine: slots)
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

    /// Head to mid-shin from the side most of the work lands on, framed
    /// the same way on every card so the lit regions are what differs.
    private var glyph: some View {
        GeometryReader { geo in
            let frame = Self.bodyFrame(tileAspect: geo.size.width / max(geo.size.height, 1))
            let width = geo.size.width / frame.width
            let height = geo.size.height / frame.height
            // Prime movers only: across a whole routine the assisting wash
            // covers the torso like a shirt and hides what the day trains.
            MuscleMapView(
                highlights: summary.highlights.filter { $0.value == .primary },
                orientation: summary.side == .front ? .front : .back,
                primaryColor: AppColor.trainingPrimaryMuscleTint,
                identifiesOnTap: false
            )
            .frame(width: width, height: height)
            .offset(x: -frame.minX * width, y: -frame.minY * height)
        }
        .clipped()
        // No tile behind the body: the figure stands free on the card, and
        // the shins fade out instead of ending on a hard crop line.
        .mask {
            LinearGradient(
                stops: [.init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
        }
        .drawingGroup()
        .frame(width: Self.figureSize.width, height: Self.figureSize.height)
        .accessibilityHidden(true)
    }

    private static let figureSize = CGSize(width: 60, height: 88)

    /// Unit rect of the artwork the tile shows: from just above the head
    /// (1% down) to mid-shin (73.5%), as wide as the tile's shape allows,
    /// centred on the body's midline.
    private static func bodyFrame(tileAspect: CGFloat) -> CGRect {
        let top: CGFloat = 0.01
        let height: CGFloat = 0.725
        let width = min(1, tileAspect * height / TrainingAnatomy.aspect)
        let midline = CGFloat(TrainingAnatomy.mirrorAxis / 1024)
        return CGRect(x: min(max(midline - width / 2, 0), 1 - width), y: top, width: width, height: height)
    }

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
                    highlights: [.pecSternal: .primary, .deltAnterior: .primary, .tricepsLateral: .secondary],
                    side: .front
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
                    highlights: [:],
                    side: .front
                ),
                onOpen: {},
                onStart: {}
            )
        }
        .padding(Spacing.screenPadding)
    }
    .preferredColorScheme(.dark)
}
