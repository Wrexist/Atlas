import SwiftUI

/// A muscle group drawn as the app's own body (the AnatomyV2 figure every
/// muscle map uses) with the group's muscles lit in the accent, so a filter
/// tile or a routine badge shows *where* on the body it trains instead of a
/// generic SF Symbol. `nil` is the bare figure, for "All".
struct MuscleGroupFigure: View {
    let group: MuscleGroup?
    @Environment(\.colorScheme) private var colorScheme

    /// The tint is multiplied onto the grey body, which darkens it; on a
    /// dark surface the lighter accent keeps the lit region readable.
    private var tint: Color {
        colorScheme == .dark ? AppColor.accentLight : AppColor.accentPrimary
    }

    var body: some View {
        MuscleMapView(
            highlights: Self.highlights(for: group),
            orientation: Self.showsBack(group) ? .back : .front,
            primaryColor: tint,
            identifiesOnTap: false
        )
        .overlay(alignment: .bottomTrailing) {
            // Cardio and mobility train no one region, so the bare body
            // carries a badge instead of a lit muscle.
            if let badge = Self.badge(for: group) {
                Image(systemName: badge)
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(tint)
                    .padding(Spacing.xs)
                    .background(Circle().fill(AppColor.surfaceElevated))
                    .overlay(Circle().stroke(tint.opacity(0.5), lineWidth: 1))
            }
        }
        .accessibilityHidden(true)
    }

    static func badge(for group: MuscleGroup?) -> String? {
        switch group {
        case .cardioMobility: "heart.fill"
        case .mobility:       "figure.flexibility"
        default:              nil
        }
    }

    /// Back muscles and glutes only show from behind.
    static func showsBack(_ group: MuscleGroup?) -> Bool {
        group == .back || group == .glutes
    }

    static func muscles(for group: MuscleGroup?) -> [AnatomicalMuscle] {
        switch group {
        case .chest:     [.pecClavicular, .pecSternal]
        case .back:      [.trapsUpper, .trapsLower, .rhomboids, .lats, .lowerBack]
        case .shoulders: [.deltAnterior, .deltLateralFront]
        case .arms:      [.biceps, .forearmFront]
        case .legs:      [.quadRectus, .quadLateralis, .quadMedialis, .adductors, .tibialis]
        case .glutes:    [.glutes, .gluteMedius]
        case .core:      [.abdominals, .obliques]
        case .fullBody:  AnatomicalMuscle.allCases.filter { !$0.isBack && $0 != .neck }
        case .cardioMobility, .mobility, nil: []
        }
    }

    static func highlights(for group: MuscleGroup?) -> [AnatomicalMuscle: MuscleHighlight] {
        Dictionary(uniqueKeysWithValues: muscles(for: group).map { ($0, .primary) })
    }
}

#Preview {
    HStack {
        ForEach([nil] + MuscleGroup.allCases.map(Optional.some), id: \.self) { group in
            MuscleGroupFigure(group: group).frame(height: 48)
        }
    }
    .padding()
    .background(AppColor.background)
}
