import Foundation
import WidgetKit

/// Writes today's Now line to the App Group for the Now widget, as a
/// timeline for the rest of the day, and reloads only that widget.
/// Skips the work when the input hasn't changed, and the write when the
/// snapshot hasn't, so Today and every store save can call it without
/// spending the widget's reload budget.
@MainActor
final class NowWidgetPublisher {
    static let shared = NowWidgetPublisher()

    private var lastPublished: NowWidgetSnapshot?
    private var lastInput: NowActionEngine.Input?
    private var lastDay: Date?
    /// The latest publish; an older one finishing late is dropped.
    private var generation = 0
    private var pendingRefresh: Task<Void, Never>?

    /// How long `setNeedsRefresh` waits for a burst of changes to settle.
    static let refreshDelay: Duration = .milliseconds(500)

    private init() {}

    /// Republishes today from the stores, whichever screen is showing,
    /// or none: a dose ticked on the Watch or a meal logged from a
    /// notification must not leave the lock screen asking for it.
    /// Nothing before onboarding is done, when Today doesn't exist yet.
    /// Returns the input it planned from, so the other widgets' payloads
    /// read the same times without reading the stores again.
    @discardableResult
    func refresh(from dataStore: DataStore, now: Date = Date()) -> NowActionEngine.Input? {
        pendingRefresh?.cancel()
        pendingRefresh = nil
        guard UserDefaults.standard.bool(forKey: Self.onboardingKey) else { return nil }
        let input = NowInputReader.todayInput(dataStore: dataStore, now: now)
        publish(input, now: now)
        return input
    }

    /// `refresh` once changes stop arriving, for sources that can change
    /// several times in a row: the fridge, the routines, a workout. Goes
    /// through `DataStore` so a moved meal or workout time also reaches
    /// the other widgets' day plan and the Watch.
    func setNeedsRefresh(from dataStore: DataStore) {
        pendingRefresh?.cancel()
        pendingRefresh = Task {
            try? await Task.sleep(for: Self.refreshDelay)
            guard !Task.isCancelled else { return }
            dataStore.refreshDayPlanSurfaces()
        }
    }

    /// `PeptideApp`'s `@AppStorage` key.
    private static let onboardingKey = "hasCompletedOnboarding"

    func publish(_ input: NowActionEngine.Input, now: Date = Date(), calendar: Calendar = .current) {
        let day = calendar.startOfDay(for: now)
        // The whole day is derived from the input alone, so an unchanged
        // input on the same day needs no work at all.
        guard input != lastInput || day != lastDay else { return }
        lastInput = input
        lastDay = day
        generation += 1
        let current = generation
        // A publish from a notification action runs in the background:
        // held open so the app isn't suspended before the write lands.
        let backgroundTask = BackgroundTaskHandle(name: "Now widget")
        // Two days of minutes through the engine: off the main thread.
        Task.detached(priority: .utility) {
            let snapshot = Self.snapshot(for: input, on: now, calendar: calendar)
            await self.write(snapshot, generation: current)
            await backgroundTask.end()
        }
    }

    private func write(_ snapshot: NowWidgetSnapshot, generation: Int) {
        guard generation == self.generation, snapshot != lastPublished, let url = NowWidgetSnapshot.fileURL else { return }
        do {
            // The widget reads this on the Lock Screen, while the device is locked.
            try snapshot.encoded().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Remembered only once written, so the next publish retries.
            lastInput = nil
            AppLog.persistence.error("Now widget snapshot not written: \(error.localizedDescription, privacy: .public)")
            return
        }
        PersistenceService.excludeFromBackup(url)
        lastPublished = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: NowWidgetSnapshot.widgetKind)
    }

    /// Removes the snapshot on data erase, so the widget stops naming
    /// doses and dishes that no longer exist.
    func clear() {
        lastPublished = nil
        lastInput = nil
        generation += 1
        if let url = NowWidgetSnapshot.fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: NowWidgetSnapshot.widgetKind)
    }

    /// The whole of `date`'s day, one item per change of the top action,
    /// then the next morning until noon, planned from the same reminder
    /// times with nothing logged yet, so the 07:30 weigh-in shows before
    /// the app is opened. Built from the day's start rather than from
    /// now, so the same input always gives the same snapshot. Walks real
    /// minutes, so a daylight-saving day stays in time order.
    /// Pure, internal for the tests.
    nonisolated static func snapshot(
        for input: NowActionEngine.Input,
        on date: Date,
        calendar: Calendar = .current
    ) -> NowWidgetSnapshot {
        let dayStart = calendar.startOfDay(for: date)
        let midnight = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        // Set by wall clock: adding hours lands at 11 or 13 on a
        // daylight-saving morning.
        let noon = calendar.date(bySettingHour: morningHours, minute: 0, second: 0, of: midnight) ?? midnight
        var items = walk(input, from: dayStart, to: midnight, calendar: calendar)
        items += walk(nextMorning(after: input), from: midnight, to: noon, calendar: calendar)
        return NowWidgetSnapshot(items: items, validUntil: noon)
    }

    /// How far into the next day the snapshot plans without the app.
    nonisolated static let morningHours = 12

    /// One item per change of the top action between `start` and `end`.
    private nonisolated static func walk(
        _ input: NowActionEngine.Input,
        from start: Date,
        to end: Date,
        calendar: Calendar
    ) -> [NowWidgetSnapshot.Item] {
        var items: [NowWidgetSnapshot.Item] = []
        var previous: NowActionEngine.Action?
        var moment = start
        while moment < end {
            let action = NowActionEngine.actions(input, minute: NowActionEngine.minuteOfDay(moment, calendar: calendar)).first
            if items.isEmpty || action != previous {
                items.append(item(action, startsAt: moment, calendar: calendar))
                previous = action
            }
            moment.addTimeInterval(60)
        }
        return items
    }

    /// Tomorrow as far as today knows it: the same reminder times and
    /// counted meals, nothing logged. Doses, training and boxes need the
    /// app's data, so they wait until it's opened. A bedtime past midnight
    /// carries over, as it does in the app.
    nonisolated static func nextMorning(after input: NowActionEngine.Input) -> NowActionEngine.Input {
        // Today's late wake doesn't carry over: tomorrow starts on the clock.
        var meals = input.mealMinutes
        if let clock = input.clockMorning { meals[.breakfast] = clock.breakfast }
        return NowActionEngine.Input(
            countedMeals: input.countedMeals,
            mealMinutes: meals,
            weighInMinute: input.clockMorning?.weighIn ?? input.weighInMinute,
            workoutMinute: input.workoutMinute,
            waterDone: true,
            // A bedtime after midnight is tonight's, so it still shows
            // once the next day starts.
            bedtimeMinute: input.bedtimeMinute.flatMap { $0 >= 24 * 60 ? $0 - 24 * 60 : nil }
        )
    }

    private nonisolated static func item(_ action: NowActionEngine.Action?, startsAt: Date, calendar: Calendar) -> NowWidgetSnapshot.Item {
        guard let action else {
            return NowWidgetSnapshot.Item(
                startsAt: startsAt,
                title: String(localized: "Nothing left for today"),
                detail: nil,
                systemImage: "checkmark",
                isDue: true,
                isSensitive: false,
                isDone: true
            )
        }
        return NowWidgetSnapshot.Item(
            startsAt: startsAt,
            title: action.kind.title,
            detail: action.detail(on: startsAt, calendar: calendar),
            systemImage: action.kind.systemImage,
            isDue: action.isDue,
            isSensitive: action.kind.isSensitive
        )
    }
}

private extension NowActionEngine.Kind {
    /// A compound or a dish names something about the user's health;
    /// the lock screen hides it until the phone is unlocked.
    var isSensitive: Bool {
        switch self {
        // "Before your dose" gives a dose schedule away too.
        case .dose, .eatNow(_?), .meal(_, _?, _, _), .meal(_, _, true, _), .beforeLeaving(_?, _): true
        default: false
        }
    }
}
