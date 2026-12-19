import BackgroundTasks
import SwiftUI
import UIKit

/// Performs a `QuickAction` inside the running app, whichever surface it
/// came from: a home-screen shortcut, a Control Center control, a widget
/// link or a `peptidex://quick/…` URL.
@MainActor
enum QuickActionRouter {
    static func perform(_ action: QuickAction, appState: AppState, dataStore: DataStore) {
        // Sheets present from the root and can't stack on an open modal.
        // Starting a workout lands on the one already running, if any.
        appState.dismissModalsForRouting(keepingActiveWorkout: action == .startWorkout)

        switch action {
        case .scanMeal:
            appState.afterRoutingDismissals { appState.presentedQuickSheet = .scanMeal }
        case .logWeight:
            appState.afterRoutingDismissals { appState.presentedQuickSheet = .logWeight }
        case .logWater:
            let log = logGlass(at: Date(), into: dataStore)
            Haptics.success()
            appState.openOnToday(.today)
            appState.afterRoutingDismissals { appState.pendingWaterToast = log }
        case .startWorkout:
            appState.selectedTab = .train
            guard WorkoutSessionService.shared.activeSession == nil else { return }
            // A cold-launch shortcut can arrive before any screen loaded the
            // routines; an empty list would start a blank workout.
            if !RoutineStore.shared.hasLoaded { RoutineStore.shared.load() }
            // The same routine Today's Now card and Train's button offer.
            let routine = TrainOverviewView.todaysRoutine(
                planned: EveningClose.plan(for: Date())?.routineID,
                from: RoutineStore.shared.routines,
                history: dataStore.finishedWorkoutHistory(),
                pause: dataStore.profile.routinePause
            )
            if let routine {
                RoutineStore.shared.startWorkout(from: routine)
            } else {
                WorkoutSessionService.shared.startWorkout()
            }
        }
    }

    /// Long-press menu on the app icon, titled in the app's language.
    static func installHomeScreenShortcuts() {
        UIApplication.shared.shortcutItems = QuickAction.allCases.map { action -> UIApplicationShortcutItem in
            UIApplicationShortcutItem(
                type: action.rawValue,
                localizedTitle: String(localized: action.title),
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: action.systemImage)
            )
        }
    }

    // MARK: - Water taps from outside the app

    /// Applies every glass tapped in Control Center or on a widget since
    /// the last drain, stamped with the time of the tap.
    static func drainPendingWater(into dataStore: DataStore) {
        let taps = PendingWaterLogStore.drain()
        guard !taps.isEmpty else { return }
        for tappedAt in taps {
            logGlass(at: tappedAt, into: dataStore)
        }
        dataStore.flushPendingSave()
    }

    /// The notice and reminder re-plan after the last "Log my usual" tap,
    /// kept so the control's intent can wait for them even when the launch
    /// drain took the tap first.
    private static var usualMealFollowUp: Task<Void, Never>?

    /// Logs the control's queued "Log my usual" tap, and says what it did:
    /// the control itself shows nothing after a press. Returns the
    /// follow-up work for a caller that must not return before it ends.
    @discardableResult
    static func drainPendingUsualMeal(into dataStore: DataStore) -> Task<Void, Never>? {
        guard let tappedAt = PendingUsualMealStore.drain() else { return usualMealFollowUp }
        let result = LogUsualMealIntent.log(in: dataStore, at: tappedAt)
        usualMealFollowUp = Task {
            await NotificationDelegate.reportUsualMeal(result)
            if case .logged = result { await DailyReminderScheduler.reconcile(dataStore: dataStore) }
        }
        return usualMealFollowUp
    }

    /// Drains the water inbox the moment a tap is queued while the app
    /// process is alive. Caller retains the token for the process lifetime.
    static func observePendingWater() -> PendingDoseLogProcessor.ObservationToken {
        let token = PendingDoseLogProcessor.ObservationToken()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(token).toOpaque(),
            { _, _, _, _, _ in
                Task { @MainActor in
                    QuickActionRouter.drainPendingWater(into: IntentDataStore.resolve())
                }
            },
            CrossProcessNotification.pendingWaterLogQueued as CFString,
            nil,
            .deliverImmediately
        )
        return token
    }

    @discardableResult
    private static func logGlass(at date: Date, into dataStore: DataStore) -> WaterGlassLog {
        let glass = TodayChecklistEngine.glassFluidOunces(for: dataStore.profile.bodyMetrics.unit)
        dataStore.logWater(fluidOunces: glass, date: date)
        return WaterGlassLog(fluidOunces: glass, date: date)
    }
}

/// Root-presented sheets a quick action can open.
enum QuickActionSheet: String, Identifiable {
    case scanMeal, logWeight
    var id: String { rawValue }
}

// MARK: - Home-screen shortcut plumbing

/// SwiftUI has no hook for home-screen quick actions, so a minimal app
/// delegate installs a scene delegate that forwards them to
/// `QuickActionInbox`, which `PeptideApp` watches. It also listens for
/// the Live Activity, widget and Control Center buttons.
final class AtlasAppDelegate: NSObject, UIApplicationDelegate {
    private var workoutActionToken: PendingDoseLogProcessor.ObservationToken?
    private var doseLogToken: PendingDoseLogProcessor.ObservationToken?
    private var waterToken: PendingDoseLogProcessor.ObservationToken?

    /// Registered here rather than in a view because iOS may launch the
    /// app in the background just to run a Live Activity, widget or
    /// control intent, and no scene builds on that launch.
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        MainActor.assumeIsolated {
            PendingWorkoutActionStore.applyInProcess = { WorkoutActivityActionProcessor.drain() }
            PendingDoseLogStore.applyInProcess = { PendingDoseLogProcessor.drainAndReconcile() }
            PendingFastEndStore.applyInProcess = { FastingActivityActionProcessor.drain() }
            PendingWaterLogStore.applyInProcess = { QuickActionRouter.drainPendingWater(into: IntentDataStore.resolve()) }
            PendingUsualMealStore.applyInProcess = {
                _ = await QuickActionRouter.drainPendingUsualMeal(into: IntentDataStore.resolve())?.value
            }
            PendingSupplementsTakenStore.applyInProcess = {
                _ = await RoutineQuickLog.drainPendingSupplements(into: IntentDataStore.resolve())?.value
            }
            PendingHabitDoneStore.applyInProcess = {
                _ = await RoutineQuickLog.drainPendingHabits(into: IntentDataStore.resolve())?.value
            }
            PendingNowMealStore.applyInProcess = {
                _ = await NowWidgetDoneProcessor.drainPendingMeals(into: IntentDataStore.resolve())?.value
            }
            registerDoseWindowCloseTask()
            registerDayRolloverTask()
            workoutActionToken = WorkoutActivityActionProcessor.startObserving()
            doseLogToken = PendingDoseLogProcessor.startObserving()
            waterToken = QuickActionRouter.observePendingWater()
            WorkoutActivityActionProcessor.drain()
            let store = IntentDataStore.resolve()
            FastingActivityActionProcessor.drain()
            PendingDoseLogProcessor.drain(into: store)
            QuickActionRouter.drainPendingWater(into: store)
            QuickActionRouter.drainPendingUsualMeal(into: store)
            RoutineQuickLog.drainPendingSupplements(into: store)
            RoutineQuickLog.drainPendingHabits(into: store)
            NowWidgetDoneProcessor.drainPendingMeals(into: store)
            store.reconcileDoseLiveActivities()
            // Health delivers new active energy in the background only to
            // an observer registered during launch.
            if store.profile.healthConnected {
                ActivityRingsPublisher.shared.startBackgroundUpdates()
            }
        }
        return true
    }

    /// Ends dose Live Activities whose window has closed when iOS wakes
    /// the app for the refresh `DoseLiveActivityService` scheduled. Must
    /// be registered before launch finishes.
    private func registerDoseWindowCloseTask() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: DoseLiveActivityService.windowCloseTaskIdentifier,
            using: .main
        ) { task in
            MainActor.assumeIsolated {
                let ends = IntentDataStore.resolve().reconcileDoseLiveActivities()
                // The app may be suspended once the task completes, so
                // the end requests have to land first.
                let work = Task {
                    for end in ends { await end.value }
                    guard !Task.isCancelled else { return }
                    task.setTaskCompleted(success: true)
                }
                // Out of budget: stop and complete once, so iOS suspends
                // the app instead of terminating it and throttling later
                // refreshes.
                task.expirationHandler = {
                    work.cancel()
                    task.setTaskCompleted(success: false)
                }
            }
        }
    }

    /// Rolls the widgets, the Watch and the dose Live Activities over to
    /// the new day when iOS wakes the app for the refresh
    /// `DayRolloverRefresh` scheduled; `handleAppActivation` asks for the
    /// next one. Must be registered before launch finishes.
    private func registerDayRolloverTask() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: DayRolloverRefresh.taskIdentifier,
            using: .main
        ) { task in
            MainActor.assumeIsolated {
                let ends = IntentDataStore.resolve().handleDayRollover()
                // The app may be suspended once the task completes, so
                // the Live Activity requests have to land first.
                let work = Task {
                    for end in ends { await end.value }
                    guard !Task.isCancelled else { return }
                    task.setTaskCompleted(success: true)
                }
                task.expirationHandler = {
                    work.cancel()
                    task.setTaskCompleted(success: false)
                }
            }
        }
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        // Cold launch from a shortcut arrives here, not in the scene delegate.
        if let item = options.shortcutItem {
            MainActor.assumeIsolated { QuickActionInbox.shared.pending = QuickAction(rawValue: item.type) }
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = AtlasSceneDelegate.self
        return configuration
    }
}

final class AtlasSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let action = QuickAction(rawValue: shortcutItem.type)
        MainActor.assumeIsolated { QuickActionInbox.shared.pending = action }
        completionHandler(action != nil)
    }
}
