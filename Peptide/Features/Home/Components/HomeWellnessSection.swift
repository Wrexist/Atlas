import SwiftUI

/// Today's check-in sheet, pre-filled with today's entry or else a
/// check-in from the last couple of days. Today hosts it at screen level,
/// outside the check-in card, so the card can shrink on save.
private struct DailyCheckInSheetModifier: ViewModifier {
    @Environment(DataStore.self) private var dataStore
    @Binding var isPresented: Bool

    /// A recent earlier check-in to pre-fill from, so the user nudges
    /// yesterday's values instead of starting from a neutral 3.
    private var yesterdayOutcome: OutcomeEntry? {
        OutcomeEntry.prefillSource(in: dataStore.profile.outcomeHistory, now: Date(), calendar: .current)
    }

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            OutcomeCheckInSheet(
                date: Date(),
                initial: dataStore.outcome(),
                previousEntry: yesterdayOutcome,
                initialFeelings: Feeling.decoded(HealthJournalStore.shared.entry(on: Date())?.feelings),
                onSave: { entry, feelings in
                    dataStore.logOutcome(entry)
                    // Device-local: the words never ride along on the synced check-in.
                    HealthJournalStore.shared.setFeelings(feelings, mood: .init(checkInScore: entry.mood), on: entry.date)
                    Haptics.success()
                    isPresented = false
                },
                onCancel: { isPresented = false }
            )
            .liquidGlassPresentation()
        }
        .closesSheetForRouting($isPresented)
    }
}

extension View {
    func dailyCheckInSheet(isPresented: Binding<Bool>) -> some View {
        modifier(DailyCheckInSheetModifier(isPresented: isPresented))
    }
}
