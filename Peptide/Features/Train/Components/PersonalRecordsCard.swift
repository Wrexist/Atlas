import SwiftUI

/// The exercise's standing bests, so the number to beat is one tap away
/// before a session rather than only on a fresh-save recap.
struct PersonalRecordsCard: View {
    let bests: [PersonalRecord.Best]
    let unit: MeasurementUnit

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "trophy.fill")
                        .foregroundStyle(AppColor.achievement)
                        .accessibilityHidden(true)
                    Text("Personal records").font(AppFont.headline)
                }
                .accessibilityAddTraits(.isHeader)
                ForEach(bests) { best in
                    if best.id != bests.first?.id { Divider() }
                    row(best)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("exercise-personal-records")
    }

    private func row(_ best: PersonalRecord.Best) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(best.kind.title).font(AppFont.subheadline)
                if let achievedAt = best.achievedAt {
                    Text(achievedAt.formatted(date: .abbreviated, time: .omitted))
                        .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                }
            }
            Spacer(minLength: Spacing.sm)
            Text(best.kind.valueLabel(best.value, unit: unit))
                .font(AppFont.headline).monospacedDigit().fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

extension PersonalRecord {
    /// One standing best and the day it was set.
    struct Best: Identifiable, Hashable {
        let kind: PRDetectionService.DetectedPR.Kind
        let value: Double
        let achievedAt: Date?
        var id: PRDetectionService.DetectedPR.Kind { kind }
    }

    /// The bests worth showing, heaviest-lift first; a kind never logged
    /// (or logged as zero) is left out rather than shown as "0 kg".
    var bests: [Best] {
        let candidates: [(PRDetectionService.DetectedPR.Kind, Double?, Date?)] = [
            (.estimatedOneRepMax, bestEstimatedOneRepMaxKg, bestEstimatedOneRepMaxAt),
            (.absoluteWeight, bestAbsoluteWeightKg, bestAbsoluteWeightAt),
            (.sessionVolume, bestSessionVolumeKg, bestSessionVolumeAt),
            (.bodyweightReps, bestRepsBodyweight.map(Double.init), bestRepsBodyweightAt),
        ]
        return candidates.compactMap { kind, value, date in
            guard let value, value > 0 else { return nil }
            return Best(kind: kind, value: value, achievedAt: date)
        }
    }
}

extension PRDetectionService.DetectedPR.Kind {
    /// Shared by the recap's "New PRs" and the exercise detail, so a record
    /// reads the same wherever it shows.
    var title: String {
        switch self {
        case .estimatedOneRepMax: String(localized: "Estimated 1RM")
        case .absoluteWeight: String(localized: "Heaviest set")
        case .sessionVolume: String(localized: "Exercise volume")
        case .bodyweightReps: String(localized: "Most reps")
        }
    }

    func valueLabel(_ value: Double, unit: MeasurementUnit) -> String {
        if self == .bodyweightReps {
            let reps = Int(value)
            return reps == 1 ? String(localized: "1 rep") : String(localized: "\(reps) reps")
        }
        return unit.weightValue(value, fractionDigits: 0...2) + " " + unit.weightSuffix
    }
}
