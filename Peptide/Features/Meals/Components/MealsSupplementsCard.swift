import SwiftUI

/// The day's supplements on the Meals tab, the same list and checks as
/// Today's checklist: both read `DataStore.profile.supplements`, so a
/// check here shows on Today and the other way round. Follows the diary's
/// day, so a past day's supplements can be back-filled beside its meals.
/// With none set up it offers them on today only, and on a past day it
/// steps aside.
struct MealsSupplementsCard: View {
    @Environment(DataStore.self) private var dataStore
    /// The diary day being viewed.
    let day: Date
    @State private var showSupplements = false

    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    private var rows: [SupplementEngine.Row] {
        let rows = SupplementEngine.rows(dataStore.profile.supplements, on: day, calendar: .current)
        guard isToday else { return rows }
        return SupplementPlanEngine.markingLateCaffeine(
            rows, work: dataStore.profile.workSchedule, closed: EveningClose.closed(on: day), on: day, calendar: .current
        )
    }

    var body: some View {
        let rows = self.rows
        Group {
            if !rows.isEmpty {
                list(rows)
            } else if isToday {
                addOffer
            }
        }
        .sheet(isPresented: $showSupplements) {
            SupplementsSheet()
                .environment(dataStore)
                .liquidGlassPresentation()
        }
        .closesSheetForRouting($showSupplements)
    }

    private func list(_ rows: [SupplementEngine.Row]) -> some View {
        let taken = rows.filter(\.isTaken).count
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            HomeSectionHeader(title: "Supplements", marked: true) {
                HStack(spacing: Spacing.md) {
                    Text("\(taken)/\(rows.count)")
                        .font(AppFont.scaled(16, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(taken == rows.count ? AppColor.accentPrimary : AppColor.textSecondary)
                        .accessibilityLabel("\(taken) of \(rows.count) taken")
                    if isToday { manageButton }
                }
            }
            GlassCard {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { rowDivider }
                        SupplementCheckRow(row: row, isPastDay: !isToday, onToggle: toggle)
                    }
                }
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: rows)
    }

    private var manageButton: some View {
        Button("Manage") {
            Haptics.impact(.light)
            showSupplements = true
        }
        .font(AppFont.subheadline.weight(.semibold))
        .foregroundStyle(AppColor.accentPrimary)
        .minimumHitArea()
        .buttonStyle(ScalePressStyle())
        .accessibilityHint("Opens your supplement list")
        .accessibilityIdentifier("supplementsManage")
    }

    private var rowDivider: some View {
        Divider()
            .overlay(AppColor.glassBorder)
            .padding(.leading, Spacing.minimumHitTarget + Spacing.md)
    }

    /// Not a task yet, so it reads as one quiet row rather than a section.
    private var addOffer: some View {
        Button {
            Haptics.impact(.light)
            showSupplements = true
        } label: {
            HStack(spacing: Spacing.md) {
                IconTile("pills.fill", size: 28)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Add supplements")
                        .font(AppFont.subheadline.weight(.semibold))
                        .foregroundStyle(AppColor.textPrimary)
                    Text("Creatine, vitamin D, omega-3")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: Spacing.sm)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.md)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens your supplement list")
    }

    private func toggle(_ id: UUID) {
        AppAnimation.with(AppAnimation.springSnappy) { dataStore.toggleSupplement(id: id, on: day) }
    }
}
