import SwiftUI

/// Republishes the lock-screen Now widget when one of its sources outside
/// `DataStore` changes, whichever tab is showing: the fridge, the
/// routines, a workout started or ended, the reminder times or the
/// evening close. `DataStore` covers its own saves.
@MainActor
struct NowWidgetRefreshModifier: ViewModifier {
    let dataStore: DataStore

    func body(content: Content) -> some View {
        content
            .onChange(of: NowInputReader.sourcesKey) { refresh() }
            .onChange(of: WorkoutSessionService.shared.activeSession?.id) { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: .dailyRemindersDidChange)) { _ in refresh() }
            .onReceive(NotificationCenter.default.publisher(for: .eveningCloseDidChange)) { _ in refresh() }
    }

    private func refresh() {
        NowWidgetPublisher.shared.setNeedsRefresh(from: dataStore)
    }
}
