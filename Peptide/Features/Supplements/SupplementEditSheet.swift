import SwiftUI

/// Name, dose, time of day and reminder for one supplement. Only the name
/// is required; the time of day orders the Today rows and is what a
/// reminder fires at.
struct SupplementEditSheet: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let supplement: Supplement
    let isNew: Bool
    let times: SupplementPlanEngine.Times
    let onSave: (Supplement) -> Void
    let onDelete: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var name: String
    @State private var dose: String
    @State private var minuteOfDay: Int?
    @State private var moment: SupplementMoment?
    @State private var reminderEnabled: Bool
    @State private var showingDeleteConfirm = false
    @State private var notificationsDenied = false

    @FocusState private var nameFocused: Bool

    init(
        supplement: Supplement,
        isNew: Bool,
        times: SupplementPlanEngine.Times,
        onSave: @escaping (Supplement) -> Void,
        onDelete: @escaping (UUID) -> Void
    ) {
        self.supplement = supplement
        self.isNew = isNew
        self.times = times
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: supplement.name)
        _dose = State(initialValue: supplement.dose)
        _minuteOfDay = State(initialValue: supplement.minuteOfDay)
        _moment = State(initialValue: supplement.moment)
        _reminderEnabled = State(initialValue: supplement.reminderEnabled)
    }

    /// Cancel and swipe-down ask before throwing away typed edits.
    private var hasChanges: Bool {
        name != supplement.name || dose != supplement.dose
            || minuteOfDay != supplement.minuteOfDay || moment != supplement.moment
            || reminderEnabled != supplement.reminderEnabled
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The catalog entry the typed name is, or the one it was added from
    /// while the name is unchanged.
    private var catalogEntry: SupplementCatalogEntry? {
        SupplementCatalog.entry(named: trimmedName)
            ?? (trimmedName == supplement.name ? SupplementCatalog.entry(for: supplement) : nil)
    }

    private var hasScannedAmounts: Bool {
        !(supplement.ingredients ?? []).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    medallion
                    VStack(spacing: Spacing.md) {
                        GlassTextField(placeholder: "Name", text: $name, icon: nil, focus: $nameFocused)
                            .submitLabel(.done)
                        GlassTextField(placeholder: "Dose (optional)", text: $dose, icon: nil)
                            .submitLabel(.done)
                        if hasScannedAmounts {
                            Text("Changing the dose replaces the amounts read from the label.")
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if let entry = catalogEntry {
                        infoLink(entry)
                    }
                    timeSection
                    if !isNew {
                        shoppingButton
                        deleteButton
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .readableContentWidth()
            }
            .background(AppColor.background.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .pinnedFooter {
                PrimaryCTAButton(title: isNew ? "Add supplement" : "Save changes", icon: isNew ? "plus" : nil) {
                    commit()
                }
                .disabled(trimmedName.isEmpty)
            }
            .navigationTitle(isNew ? "New supplement" : "Edit supplement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges) { dismiss() }
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .onAppear {
                if isNew { nameFocused = true }
            }
            .task {
                if reminderEnabled {
                    notificationsDenied = await NotificationService.shared.checkAuthorization() == .denied
                }
            }
            // Asking here is what lets the reminder fire for someone who
            // skipped notifications in onboarding.
            .onChange(of: reminderEnabled) { _, enabled in
                guard enabled else { return }
                Task {
                    notificationsDenied = !(await NotificationService.shared.requestAuthorization())
                }
            }
        }
    }

    private var medallion: some View {
        Image(systemName: supplement.symbol)
            .font(AppFont.scaled(32, weight: .semibold, relativeTo: .title1, in: min(dynamicTypeSize, .xxxLarge)))
            .foregroundStyle(AppColor.accentLight)
            .frame(width: 88, height: 88)
            .background {
                Circle()
                    .fill(AppColor.accentPrimary.opacity(0.12))
                    .overlay { Circle().strokeBorder(AppColor.accentPrimary.opacity(0.5), lineWidth: 1.5) }
            }
            .accessibilityHidden(true)
    }

    // MARK: - Catalog

    private func infoLink(_ entry: SupplementCatalogEntry) -> some View {
        NavigationLink {
            SupplementInfoView(entry: entry)
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: entry.timing.symbol)
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.accentLight)
                    .frame(width: Spacing.xxl)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(entry.timing.title)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("Dose, combinations and what to watch out for")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                }
                Spacer(minLength: Spacing.sm)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.controlCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Time and reminder

    /// The moments of the day rather than a clock, laid out in a grid;
    /// the one the catalog recommends is marked. Tapping the selected one
    /// again makes it "any time".
    private var timeSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("When do you take it?")
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.sm), count: 3), spacing: Spacing.sm) {
                ForEach(SupplementMoment.allCases) { option in
                    momentChip(option)
                }
            }

            if let minuteOfDay {
                reminderToggle(minuteOfDay: minuteOfDay)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                if reminderEnabled && notificationsDenied {
                    notificationsDeniedRow
                }
            } else {
                Text("Pick when you take it to get a reminder.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: minuteOfDay)
    }

    /// The catalog's best moment for the name as typed.
    private var bestMoment: SupplementMoment? {
        catalogEntry.flatMap { SupplementPlanEngine.moments(for: $0.timing).first }
    }

    private func momentChip(_ option: SupplementMoment) -> some View {
        let isSelected = moment == option
        let isBest = bestMoment == option
        return Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy) {
                moment = isSelected ? nil : option
                minuteOfDay = isSelected ? nil : times.minute(of: option)
            }
        } label: {
            VStack(spacing: Spacing.xs) {
                Image(systemName: option.symbol)
                    .font(AppFont.scaled(16, weight: .medium))
                    .accessibilityHidden(true)
                Text(option.title)
                    .font(AppFont.chipText)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                Text(isBest ? String(localized: "Best") : (Supplement(name: "", minuteOfDay: times.minute(of: option)).timeText() ?? ""))
                    .font(AppFont.badgeSmall)
                    .monospacedDigit()
                    .foregroundStyle(isBest ? AppColor.accentInkOnWash : AppColor.textTertiary)
            }
            .foregroundStyle(isSelected ? AppColor.accentInkOnWash : AppColor.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.md)
            .frame(minHeight: Spacing.minimumHitTarget)
            .glassControl(
                .rect(cornerRadius: Spacing.controlCornerRadius),
                tint: isSelected ? AppColor.accentPrimary.opacity(0.18) : nil,
                border: isSelected ? AppColor.glassBorderActive : AppColor.glassBorder,
                interactive: false
            )
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint(isBest ? Text("Recommended for this supplement") : Text(""))
    }

    private func reminderToggle(minuteOfDay: Int) -> some View {
        let time = Supplement(name: name, minuteOfDay: minuteOfDay).timeText() ?? ""
        return Toggle(isOn: $reminderEnabled) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Remind me")
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                Text("At \(time), until it's checked off")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
            }
        }
        .tint(AppColor.accentPrimary)
        .padding(Spacing.lg)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
    }

    private var notificationsDeniedRow: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(AppFont.scaled(11))
                    .foregroundStyle(AppColor.warning)
                    .accessibilityHidden(true)
                Text("Notifications are off for Atlas. Turn them on in Settings.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: Spacing.minimumHitTarget)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Shopping list

    private var shoppingButton: some View {
        let listed = ShoppingListStore.shared.isListed(supplement)
        return GlassButton(
            title: listed ? "On your shopping list" : "Add to shopping list",
            icon: listed ? "checkmark" : "cart.badge.plus",
            style: .secondary,
            isFullWidth: true
        ) {
            Haptics.impact(.light)
            ShoppingListStore.shared.add(supplement)
        }
        .disabled(listed)
    }

    // MARK: - Delete

    private var deleteButton: some View {
        GlassButton(title: "Delete supplement", icon: "trash", style: .destructive, isFullWidth: true) {
            showingDeleteConfirm = true
        }
        .confirmationDialog("Delete this supplement?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                onDelete(supplement.id)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes it and its history from your list. This can't be undone.")
        }
    }

    // MARK: - Commit

    private func commit() {
        guard !trimmedName.isEmpty else { return }
        var updated = supplement
        updated.name = trimmedName
        updated.dose = dose.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.dose != supplement.dose {
            updated.ingredients = nil
            updated.servingsPerDay = nil
        }
        updated.minuteOfDay = minuteOfDay
        updated.moment = moment
        updated.reminderEnabled = minuteOfDay != nil && reminderEnabled
        if updated.minuteOfDay != supplement.minuteOfDay || updated.moment != supplement.moment {
            // A time the user just picked starts the learning over.
            updated.takenMinutes = []
        }
        updated.catalogID = catalogEntry?.id
        if updated.symbol == Supplement.defaultSymbol, let entry = catalogEntry {
            updated.symbol = entry.symbol
        }
        Haptics.success()
        onSave(updated)
        dismiss()
    }
}
