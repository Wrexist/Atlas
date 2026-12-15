import Foundation

/// The stores that never sync, carried in an Atlas backup so the backup
/// file is their portable copy: the health and wins journals, the week's
/// plans, fridge and pantry,
/// weekly prep, the shopping list, equipment profiles, table moments
/// and the daily reminder switches and times. Apple Health workout-type picks ride the synced profile instead.
///
/// Photos stay out — fridge cut-outs and table stickers are files, not
/// JSON. A restored product or dish whose file isn't on the device shows
/// without its picture, as it does on a device that never had it.
///
/// Every member is optional: nil (an older backup, or a member this build
/// can't read) leaves that store as it is, and so does an empty one, so a
/// backup taken while a store was unreadable can't wipe it. Replace swaps
/// each carried store for the backup's; Merge keeps the current record on
/// a conflict and adds what only the backup holds.
struct DeviceLocalBackup: Codable, Sendable {
    var healthJournal: [HealthJournalEntry]?
    var fridgeProducts: [FridgeProduct]?
    var fridgeItems: [FridgeItem]?
    var pantryKeys: [String]?
    var prepPlans: [PrepWeek]?
    var prepBoxes: [PrepBoxBatch]?
    var prepEatenBoxes: [UUID: PrepBoxBatch]?
    var shoppingList: [ShoppingEntry]?
    var trainingLocation: TrainingLocation?
    var equipmentProfiles: [TrainingLocation: EquipmentProfile]?
    var tableMoments: [TableMoment]?
    var dailyReminders: DailyReminderSettings?
    var winsJournal: [WinsDay]?
    var weeklyIntentions: [WeeklyIntention]?

    /// What this device's stores hold now.
    @MainActor
    static func current() -> DeviceLocalBackup {
        let fridge = FridgeStore.shared
        // A fridge still unread since a locked launch would back up empty.
        fridge.reloadIfUnreadable()
        let prep = WeeklyPrepStore.shared
        let equipment = EquipmentProfileStore.shared
        return DeviceLocalBackup(
            healthJournal: HealthJournalStore.shared.entries,
            fridgeProducts: fridge.products,
            fridgeItems: fridge.items,
            pantryKeys: PantryStore.shared.manualKeys.sorted(),
            prepPlans: prep.plans,
            prepBoxes: prep.boxes,
            prepEatenBoxes: prep.eatenBoxes,
            shoppingList: ShoppingListStore.shared.entries,
            trainingLocation: equipment.location,
            equipmentProfiles: equipment.profiles,
            tableMoments: TableMomentStore.shared.moments,
            dailyReminders: DailyReminderSettings.stored(),
            winsJournal: WinsJournalStore.shared.days,
            weeklyIntentions: WeeklyIntentionStore.shared.intentions
        )
    }

    /// Writes each carried store back into this device's.
    @MainActor
    func restore(replacing: Bool) {
        if let healthJournal {
            let journal = HealthJournalStore.shared
            journal.restore(Self.merged(journal.entries, healthJournal, replacing: replacing, by: \.dayKey))
        }
        if let winsJournal {
            let wins = WinsJournalStore.shared
            wins.restore(Self.merged(wins.days, winsJournal, replacing: replacing, by: \.dayKey))
        }
        if let weeklyIntentions {
            let plans = WeeklyIntentionStore.shared
            plans.restore(Self.merged(plans.intentions, weeklyIntentions, replacing: replacing, by: \.weekKey))
        }
        if fridgeProducts != nil || fridgeItems != nil {
            let fridge = FridgeStore.shared
            // Merged against what is really in, not a locked launch's empty stand-in.
            fridge.reloadIfUnreadable()
            fridge.restore(
                products: Self.merged(fridge.products, fridgeProducts ?? [], replacing: replacing, by: \.id),
                items: Self.merged(fridge.items, fridgeItems ?? [], replacing: replacing, by: \.id)
            )
        }
        if let pantryKeys {
            let pantry = PantryStore.shared
            pantry.restore(manualKeys: Self.merged(pantry.manualKeys, Set(pantryKeys), replacing: replacing))
        }
        if prepPlans != nil || prepBoxes != nil {
            let prep = WeeklyPrepStore.shared
            prep.restore(
                plans: Self.merged(prep.plans, prepPlans ?? [], replacing: replacing, by: \.weekStart),
                boxes: Self.merged(prep.boxes, prepBoxes ?? [], replacing: replacing, by: \.id),
                eatenBoxes: Self.merged(prep.eatenBoxes, prepEatenBoxes ?? [:], replacing: replacing)
            )
        }
        if let shoppingList {
            let shopping = ShoppingListStore.shared
            shopping.restore(Self.merged(shopping.entries, shoppingList, replacing: replacing, by: \.id))
        }
        if trainingLocation != nil || equipmentProfiles != nil {
            let equipment = EquipmentProfileStore.shared
            equipment.restore(
                location: replacing ? trainingLocation ?? equipment.location : equipment.location,
                profiles: Self.merged(equipment.profiles, equipmentProfiles ?? [:], replacing: replacing)
            )
        }
        if let tableMoments {
            let tables = TableMomentStore.shared
            tables.restore(Self.merged(tables.moments, tableMoments, replacing: replacing, by: \.id))
        }
        restoreDailyReminders(replacing: replacing)
    }

    /// Replace takes the backup's reminders; Merge only fills a device
    /// that has none set yet. The caller re-plans the reminders after.
    func restoreDailyReminders(replacing: Bool, defaults: UserDefaults = .standard) {
        guard let dailyReminders, replacing || DailyReminderSettings.stored(defaults: defaults) == nil else { return }
        dailyReminders.save(defaults: defaults)
    }

    // MARK: - Merge rules

    /// Replace: the backup's records. Merge: the current ones, then each
    /// backup record whose key the current ones don't hold. An empty
    /// backup member keeps the current records either way.
    static func merged<Record, Key: Hashable>(
        _ current: [Record], _ restored: [Record], replacing: Bool, by key: (Record) -> Key
    ) -> [Record] {
        guard !restored.isEmpty else { return current }
        guard !replacing else { return restored }
        let known = Set(current.map(key))
        return current + restored.filter { !known.contains(key($0)) }
    }

    static func merged<Element: Hashable>(_ current: Set<Element>, _ restored: Set<Element>, replacing: Bool) -> Set<Element> {
        guard !restored.isEmpty else { return current }
        return replacing ? restored : current.union(restored)
    }

    static func merged<Key: Hashable, Value>(_ current: [Key: Value], _ restored: [Key: Value], replacing: Bool) -> [Key: Value] {
        guard !restored.isEmpty else { return current }
        return replacing ? restored : current.merging(restored) { mine, _ in mine }
    }
}

extension DeviceLocalBackup {
    /// Each member decodes on its own: one this build can't read is left
    /// out (nil, so its store stays as it is) instead of failing the whole
    /// backup. In an extension so the memberwise init stays.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        healthJournal = try? c.decodeIfPresent([HealthJournalEntry].self, forKey: .healthJournal)
        fridgeProducts = try? c.decodeIfPresent([FridgeProduct].self, forKey: .fridgeProducts)
        fridgeItems = try? c.decodeIfPresent([FridgeItem].self, forKey: .fridgeItems)
        pantryKeys = try? c.decodeIfPresent([String].self, forKey: .pantryKeys)
        prepPlans = try? c.decodeIfPresent([PrepWeek].self, forKey: .prepPlans)
        prepBoxes = try? c.decodeIfPresent([PrepBoxBatch].self, forKey: .prepBoxes)
        prepEatenBoxes = try? c.decodeIfPresent([UUID: PrepBoxBatch].self, forKey: .prepEatenBoxes)
        shoppingList = try? c.decodeIfPresent([ShoppingEntry].self, forKey: .shoppingList)
        trainingLocation = try? c.decodeIfPresent(TrainingLocation.self, forKey: .trainingLocation)
        equipmentProfiles = try? c.decodeIfPresent([TrainingLocation: EquipmentProfile].self, forKey: .equipmentProfiles)
        tableMoments = try? c.decodeIfPresent([TableMoment].self, forKey: .tableMoments)
        dailyReminders = try? c.decodeIfPresent(DailyReminderSettings.self, forKey: .dailyReminders)
        winsJournal = try? c.decodeIfPresent([WinsDay].self, forKey: .winsJournal)
        weeklyIntentions = try? c.decodeIfPresent([WeeklyIntention].self, forKey: .weeklyIntentions)
    }
}
