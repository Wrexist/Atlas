import Foundation

/// The user's records that never sync: they live in files and defaults on
/// this device only, so they belong to whoever used it. Delete All Data and
/// the user's Remove answer to the iCloud account-change prompt both erase
/// this one list, so neither can leave a store behind the other covers.
/// Never call it without such an explicit choice.
@MainActor
enum DeviceLocalData {
    static func eraseAll() {
        PersistenceService.shared.clearAll()
        ProgressPhotoStorage.deleteAll()
        LabReportStorage.deleteAll()
        HealthJournalStore.shared.deleteAll()
        WinsJournalStore.shared.deleteAll()
        WeeklyIntentionStore.shared.deleteAll()
        WeeklyPrepStore.shared.deleteAll()
        PantryStore.shared.deleteAll()
        ShoppingListStore.shared.deleteAll()
        FridgeStore.shared.deleteAll()
        TableMomentStore.shared.deleteAll()
        MealPhotoStore.shared.deleteAll()
        EquipmentProfileStore.shared.deleteAll()
        WorkoutTypeOverrideStore.deleteLegacy()
        AdaptiveTDEESettings.followedTargets = nil
        EveningClose.eraseAll()
        CarryOverNote.eraseAll()
        BedtimeReminderScheduler.cancel()
        EnergyDipReminderScheduler.eraseAll()
        EnergyCalibrationLedger.erase()
        EnergyHistory.erase()
        LabRetestReminderScheduler.cancel()
        DailyReminderSettings.erase()
        UserDefaults.standard.removeObject(forKey: TodayDoneEngine.enabledKey)
        // Left by the close reminder's score, which no longer reads them.
        UserDefaults.standard.removeObject(forKey: "atlas.liveDayScore.day")
        UserDefaults.standard.removeObject(forKey: "atlas.liveDayScore.score")
        UserDefaults.standard.removeObject(forKey: SleepDebtBedtimeEngine.enabledKey)
        UserDefaults.standard.removeObject(forKey: WelcomeBackEngine.enabledKey)
        UserDefaults.standard.removeObject(forKey: WelcomeBackEngine.dismissedKey)
        UserDefaults.standard.removeObject(forKey: UncountedDaysEngine.asksKey)
        UserDefaults.standard.removeObject(forKey: LowMoodSafetyEngine.dismissedAtKey)
        UserDefaults.standard.removeObject(forKey: SelfCompassionEngine.dismissedDayKey)
        ShiftChangeEngine.eraseAll()
        IgnoredReminderStore.shared.deleteAll()
        PackedBox.eraseAll()
        SkippedTraining.eraseAll()
        MilestoneReviewRecord.eraseAll()
        BackupSnapshotService.deleteAll()
        RestorePointService.deleteAll()
        FieldNoteStore.shared.deleteAll()
        ExportService.shared.clearExports()
        AchievementService.shared.eraseAll()
        ScanCorrectionMemory.shared.eraseAll()
        PackageMemory.shared.eraseAll()
        Task {
            await BarcodeScanHistory.shared.removeAll()
            await BarcodeProductCache.shared.clear()
            await FoodSpotlightService.shared.removeAll()
        }
    }
}
