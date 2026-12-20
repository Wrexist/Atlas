import Foundation
import SwiftData

// MARK: - Shared codec (reused by all model conversions)

private let sdEncoder: JSONEncoder = {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    // Deterministic output: `StoredProfile.update(from:)` compares the
    // fresh encoding against the stored bytes to decide whether a
    // column actually changed (an untouched column is what lets
    // CloudKit merge concurrent edits). Without sorted keys, dictionary
    // fields re-encode in random order and every save looks like a
    // change.
    e.outputFormatting = [.sortedKeys]
    return e
}()

private let sdDecoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return d
}()

/// Assigns only a value that differs. Every assignment marks the CloudKit
/// field dirty and re-exports it on the next sync, so rewriting unchanged
/// rows on each save would re-upload the whole table.
func assignIfChanged<Root: AnyObject, Value: Equatable>(
    _ root: Root, _ keyPath: ReferenceWritableKeyPath<Root, Value>, _ value: Value
) {
    if root[keyPath: keyPath] != value { root[keyPath: keyPath] = value }
}

// MARK: - StoredProtocol

@Model
final class StoredProtocol {
    // CloudKit-backed stores impose two schema constraints, both
    // required for `SwiftDataRepository.makeCloudContainer()` to
    // succeed: (1) no `@Attribute(.unique)` — uniqueness is enforced
    // by the fetch-then-update-or-insert pattern in
    // `SwiftDataRepository.saveProtocols`; (2) every non-relationship
    // attribute must be optional or carry a default value. Without
    // the defaults the container init throws and the fallback chain
    // silently drops every user to a local-only store.
    var id: UUID = UUID()
    var name: String = ""
    var cycleLengthWeeks: Int = 8
    var startDate: Date = Date()
    var statusRaw: String = "active"
    var notes: String = ""
    var peptideData: Data = Data()     // JSON-encoded [Peptide]
    var scheduleData: Data = Data()    // JSON-encoded EncodedSchedule (or legacy ProtocolSchedule)
    var authorName: String?
    var authorHandle: String?
    var forkedFromStackIdString: String?
    var createdAt: Date?

    init(id: UUID, name: String, cycleLengthWeeks: Int, startDate: Date,
         statusRaw: String, notes: String, peptideData: Data, scheduleData: Data,
         authorName: String? = nil, authorHandle: String? = nil,
         forkedFromStackIdString: String? = nil, createdAt: Date? = nil) {
        self.id = id
        self.name = name
        self.cycleLengthWeeks = cycleLengthWeeks
        self.startDate = startDate
        self.statusRaw = statusRaw
        self.notes = notes
        self.peptideData = peptideData
        self.scheduleData = scheduleData
        self.authorName = authorName
        self.authorHandle = authorHandle
        self.forkedFromStackIdString = forkedFromStackIdString
        self.createdAt = createdAt
    }

    static func make(from proto: PeptideProtocol) throws -> StoredProtocol {
        let peptideData = try sdEncoder.encode(proto.peptides)
        let scheduleData = try sdEncoder.encode(EncodedSchedule(from: proto))
        return StoredProtocol(
            id: proto.id,
            name: proto.name,
            cycleLengthWeeks: proto.cycleLengthWeeks,
            startDate: proto.startDate,
            statusRaw: proto.status.rawValue,
            notes: proto.notes,
            peptideData: peptideData,
            scheduleData: scheduleData,
            authorName: proto.authorName,
            authorHandle: proto.authorHandle,
            forkedFromStackIdString: proto.forkedFromStackId?.uuidString,
            createdAt: proto.createdAt
        )
    }

    func update(from proto: PeptideProtocol) throws {
        assignIfChanged(self, \.name, proto.name)
        assignIfChanged(self, \.cycleLengthWeeks, proto.cycleLengthWeeks)
        assignIfChanged(self, \.startDate, proto.startDate)
        assignIfChanged(self, \.statusRaw, proto.status.rawValue)
        assignIfChanged(self, \.notes, proto.notes)
        try assignIfChanged(self, \.peptideData, sdEncoder.encode(proto.peptides))
        try assignIfChanged(self, \.scheduleData, sdEncoder.encode(EncodedSchedule(from: proto)))
        assignIfChanged(self, \.authorName, proto.authorName)
        assignIfChanged(self, \.authorHandle, proto.authorHandle)
        assignIfChanged(self, \.forkedFromStackIdString, proto.forkedFromStackId?.uuidString)
        assignIfChanged(self, \.createdAt, Optional(proto.createdAt))
    }

    func toPeptideProtocol() throws -> PeptideProtocol {
        let peptides = try sdDecoder.decode([Peptide].self, from: peptideData)
        let status = ProtocolStatus(rawValue: statusRaw) ?? .active

        // Try the new wrapped format first; fall back to bare ProtocolSchedule for legacy saves.
        let schedule: ProtocolSchedule
        let overrides: [UUID: ProtocolSchedule]
        let washoutWeeks: Int
        let wrapped = try? sdDecoder.decode(EncodedSchedule.self, from: scheduleData)
        if let wrapped {
            schedule = wrapped.defaultSchedule
            overrides = wrapped.decodedOverrides
            washoutWeeks = wrapped.decodedWashoutWeeks
        } else {
            schedule = try sdDecoder.decode(ProtocolSchedule.self, from: scheduleData)
            overrides = [:]
            washoutWeeks = 0
        }

        return PeptideProtocol(
            id: id,
            name: name,
            peptides: peptides,
            schedule: schedule,
            peptideSchedules: overrides,
            peptideDoses: PeptideProtocol.dosesByID(wrapped?.doses ?? [:]),
            cycleLengthWeeks: cycleLengthWeeks,
            washoutWeeks: washoutWeeks,
            startDate: startDate,
            status: status,
            notes: notes,
            authorName: authorName,
            authorHandle: authorHandle,
            forkedFromStackId: forkedFromStackIdString.flatMap(UUID.init(uuidString:)),
            // Legacy rows predate `createdAt`; `startDate` is the same on
            // every device, so the backfill written by `update` agrees.
            createdAt: createdAt ?? startDate,
            pausedIntervals: wrapped?.pausedIntervals ?? [],
            pausedSince: wrapped?.pausedSince
        )
    }
}

/// Wrapper that lets us store both the protocol-wide default schedule and any
/// per-peptide overrides inside the existing `scheduleData` blob — avoids a
/// SwiftData schema migration.
private struct EncodedSchedule: Codable {
    let defaultSchedule: ProtocolSchedule
    let overrides: [String: ProtocolSchedule]?
    /// Wash-out duration in weeks. Optional + decode-if-present so
    /// legacy rows (written before cycle/wash-out shipped) still
    /// decode cleanly — they default to `0`, which preserves the
    /// single-cycle behaviour exactly. Encoded only when non-zero
    /// so the blob stays compact for the typical non-cycling case.
    let washoutWeeks: Int?
    /// Pause history, carried in the blob like the wash-out so adding it
    /// needs no SwiftData migration. Absent on rows written before it.
    let pausedIntervals: [DateInterval]?
    let pausedSince: Date?
    /// Per-peptide doses keyed by UUID string; absent on older rows.
    let doses: [String: String]?

    init(from proto: PeptideProtocol) {
        self.defaultSchedule = proto.schedule
        if proto.peptideSchedules.isEmpty {
            self.overrides = nil
        } else {
            self.overrides = Dictionary(uniqueKeysWithValues:
                proto.peptideSchedules.map { ($0.key.uuidString, $0.value) }
            )
        }
        self.washoutWeeks = proto.washoutWeeks > 0 ? proto.washoutWeeks : nil
        self.pausedIntervals = proto.pausedIntervals.isEmpty ? nil : proto.pausedIntervals
        self.pausedSince = proto.pausedSince
        self.doses = proto.peptideDoses.isEmpty ? nil : PeptideProtocol.dosesByKey(proto.peptideDoses)
    }

    var decodedOverrides: [UUID: ProtocolSchedule] {
        guard let overrides else { return [:] }
        // UUID(uuidString:) ignores case, so two spellings of one id can
        // collide; keep the first rather than trap.
        return Dictionary(overrides.compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        }, uniquingKeysWith: { first, _ in first })
    }

    var decodedWashoutWeeks: Int { washoutWeeks ?? 0 }
}

/// Reads only a stored peptide's id, to tell whether a row's blob
/// still matches the entry being saved.
private struct PeptideIDProbe: Decodable {
    let id: UUID
}

// MARK: - StoredEntry

@Model
final class StoredEntry {
    // See StoredProtocol — CloudKit needs no `.unique` and every
    // attribute optional-or-defaulted. Uniqueness is enforced by the
    // fetch-then-update-or-insert pattern in
    // `SwiftDataRepository.saveEntries`.
    var id: UUID = UUID()
    var protocolId: UUID = UUID()
    var date: Date = Date()
    var dose: String = ""
    var notes: String = ""
    var completed: Bool = false
    var actualDose: String?
    var actualTime: Date?
    var injectionSite: String?
    /// JSON-encoded `Peptide`: an `EntryPeptideSnapshot` for rows
    /// written since A379, the full record for older ones. Same column
    /// and format either way, so no schema change and older builds
    /// syncing through CloudKit still decode it.
    var peptideData: Data = Data()

    init(id: UUID, protocolId: UUID, date: Date, dose: String, notes: String,
         completed: Bool, actualDose: String?, actualTime: Date?,
         injectionSite: String?, peptideData: Data) {
        self.id = id
        self.protocolId = protocolId
        self.date = date
        self.dose = dose
        self.notes = notes
        self.completed = completed
        self.actualDose = actualDose
        self.actualTime = actualTime
        self.injectionSite = injectionSite
        self.peptideData = peptideData
    }

    static func make(from entry: ProtocolEntry) throws -> StoredEntry {
        let peptideData = try sdEncoder.encode(EntryPeptideSnapshot.snapshot(of: entry.peptide))
        return StoredEntry(
            id: entry.id,
            protocolId: entry.protocolId,
            date: entry.date,
            dose: entry.dose,
            notes: entry.notes,
            completed: entry.completed,
            actualDose: entry.actualDose,
            actualTime: entry.actualTime,
            injectionSite: entry.injectionSite,
            peptideData: peptideData
        )
    }

    func update(from entry: ProtocolEntry) throws {
        // A scheduled dose's id is its local wall-clock slot, so the same
        // id can come back at a new absolute time after a zone change.
        assignIfChanged(self, \.date, entry.date)
        assignIfChanged(self, \.protocolId, entry.protocolId)
        assignIfChanged(self, \.completed, entry.completed)
        assignIfChanged(self, \.actualDose, entry.actualDose)
        assignIfChanged(self, \.actualTime, entry.actualTime)
        assignIfChanged(self, \.injectionSite, entry.injectionSite)
        assignIfChanged(self, \.notes, entry.notes)
        assignIfChanged(self, \.dose, entry.dose)
        // A dose's peptide is part of its identity and never changes in
        // practice, so an existing blob — legacy full record or
        // snapshot — is left alone rather than re-exported to CloudKit.
        if storedPeptideID != entry.peptide.id {
            peptideData = try sdEncoder.encode(EntryPeptideSnapshot.snapshot(of: entry.peptide))
        }
    }

    private var storedPeptideID: UUID? {
        try? sdDecoder.decode(PeptideIDProbe.self, from: peptideData).id
    }

    /// `known` maps peptide ids to full records; a row whose id isn't in
    /// it keeps the copy it stored.
    func toProtocolEntry(resolvingFrom known: [UUID: Peptide] = [:]) throws -> ProtocolEntry {
        let stored = try sdDecoder.decode(Peptide.self, from: peptideData)
        return ProtocolEntry(
            id: id,
            protocolId: protocolId,
            peptide: EntryPeptideSnapshot.resolve(stored, in: known),
            date: date,
            dose: dose,
            notes: notes,
            completed: completed,
            actualDose: actualDose,
            actualTime: actualTime,
            injectionSite: injectionSite
        )
    }
}

// MARK: - StoredProfile

@Model
final class StoredProfile {
    // CloudKit requires every attribute optional-or-defaulted — see
    // StoredProtocol. Defaults below are placeholders only; every row
    // is created via `make(from:)`/`update(from:)` which set real values.
    var name: String = ""
    var memberSince: Date = Date()
    var healthConnected: Bool = false
    var hapticFeedbackEnabled: Bool = true
    var doseRemindersEnabled: Bool = true
    var biometricLockEnabled: Bool = false
    var goalsData: Data = Data()       // JSON-encoded [String]
    /// JSON-encoded BodyMetrics. Optional for legacy stores written before
    /// metrics existed; `toUserProfile` falls back to `.unspecified`.
    var bodyMetricsData: Data?
    /// JPEG-encoded avatar. Optional for legacy stores; nil means no avatar.
    var avatarImageData: Data?
    var bio: String?
    var primaryGoal: String?
    /// JSON-encoded `ProfileExtension` carrying the long-tail Meals /
    /// Biology / onboarding fields that don't warrant their own columns
    /// (nutrition targets, biology config, training prefs, etc.).
    /// Optional so existing rows decode cleanly — `toUserProfile` falls
    /// back to empty collections on a missing/legacy blob.
    ///
    /// High-churn feature areas are deliberately NOT in this blob any
    /// more — see the split columns below. CloudKit resolves conflicts
    /// per record field, so two devices editing independent features
    /// inside one opaque blob meant one device's blob silently
    /// overwrote the other's. Splitting the frequently-and-
    /// independently-edited areas into their own columns confines a
    /// last-writer-wins conflict to the one feature actually edited on
    /// both devices.
    var extensionData: Data?

    // Split high-churn feature areas (audit Data Integrity 04, Phase 3).
    // All optional so existing rows decode without migration; reads fall
    // back to the same key inside the legacy `extensionData` blob, so no
    // up-front data migration runs and no legacy value is discarded.
    /// JSON `MealsSlice` — meal log + per-day consumption buckets.
    var mealsData: Data?
    /// JSON `HabitsSlice` — habit definitions + check-ins.
    var habitsData: Data?
    /// JSON `MomentumSlice` — Atlas Score state + history.
    var momentumData: Data?
    /// JSON `[WeightEntry]` — weigh-in history.
    var weightHistoryData: Data?
    /// JSON `[LabValue]` — lab/biomarker entries.
    var labsData: Data?
    /// JSON `[OutcomeEntry]` — daily outcome check-ins.
    var outcomesData: Data?
    /// JSON `FoodLibrarySlice` — custom foods + favorite food IDs.
    var foodLibraryData: Data?
    /// Legacy JSON `[String: WeeklySummary]` — weekly recap cache.
    /// Retired: recaps carry health data (HRV), which Guideline
    /// 5.1.3(ii) keeps out of iCloud, so the cache now lives in
    /// `WeeklySummaryLocalStore` and this column is only ever written as
    /// nil. Kept (CloudKit can't drop a field) and still read, so
    /// `SwiftDataRepository.loadProfile` can move old values on-device.
    var summariesData: Data?

    /// Deterministic singleton marker (audit Phase 8) — the same value
    /// on every device, so the profile row is identified by declared
    /// role rather than "whatever fetch returned first". Not a unique
    /// constraint (CloudKit forbids those); duplicate rows created by
    /// two devices racing first-launch are reconciled in
    /// `SwiftDataRepository.canonicalProfileRow`.
    var singletonKey: String = StoredProfile.canonicalSingletonKey
    /// Stamped on every content-changing local save. Duplicate-row
    /// reconciliation keeps the newest row as the winner.
    var updatedAt: Date = Date()

    static let canonicalSingletonKey = "atlas.profile.primary"

    init(name: String, memberSince: Date, healthConnected: Bool,
         hapticFeedbackEnabled: Bool, doseRemindersEnabled: Bool,
         biometricLockEnabled: Bool, goalsData: Data,
         bodyMetricsData: Data? = nil,
         avatarImageData: Data? = nil,
         bio: String? = nil,
         primaryGoal: String? = nil,
         extensionData: Data? = nil) {
        self.name = name
        self.memberSince = memberSince
        self.healthConnected = healthConnected
        self.hapticFeedbackEnabled = hapticFeedbackEnabled
        self.doseRemindersEnabled = doseRemindersEnabled
        self.biometricLockEnabled = biometricLockEnabled
        self.goalsData = goalsData
        self.bodyMetricsData = bodyMetricsData
        self.avatarImageData = avatarImageData
        self.bio = bio
        self.primaryGoal = primaryGoal
        self.extensionData = extensionData
        self.singletonKey = Self.canonicalSingletonKey
        self.updatedAt = Date()
    }

    static func make(from profile: UserProfile) throws -> StoredProfile {
        let goalsData = try sdEncoder.encode(profile.goals)
        let metricsData = try sdEncoder.encode(profile.bodyMetrics)
        let extData = try sdEncoder.encode(ProfileExtension.residual(of: profile))
        let stored = StoredProfile(
            name: profile.name,
            memberSince: profile.memberSince,
            healthConnected: profile.healthConnected,
            hapticFeedbackEnabled: profile.hapticFeedbackEnabled,
            doseRemindersEnabled: profile.doseRemindersEnabled,
            biometricLockEnabled: profile.biometricLockEnabled,
            goalsData: goalsData,
            bodyMetricsData: metricsData,
            avatarImageData: profile.avatarImageData,
            bio: profile.bio.isEmpty ? nil : profile.bio,
            primaryGoal: profile.primaryGoal,
            extensionData: extData
        )
        try stored.writeSlices(from: profile)
        return stored
    }

    /// Writes `profile` into this row. `baseline` is the profile as this
    /// device last read or wrote it: a field whose new value still
    /// matches it wasn't edited here, so its column keeps whatever another
    /// device synced into it meanwhile instead of being reverted by
    /// stale in-memory state. Comparing values rather than encoded bytes
    /// also skips encoding the slices a save didn't touch. Without a
    /// baseline every column is written. Returns false when a column this
    /// build can't read kept an edit from being written.
    ///
    /// `writeLog` lets a column still holding exactly this build's last
    /// clean write skip the readability check and the merge with stored
    /// records, which decode and parse the whole column.
    @discardableResult
    func update(
        from profile: UserProfile,
        since baseline: UserProfile? = nil,
        writeLog: ProfileColumnWriteLog? = nil
    ) throws -> Bool {
        // Assign only what actually changed. Every property assignment
        // marks its CloudKit record field dirty and ships it on the next
        // sync — and an untouched field is exactly what lets CloudKit
        // merge two devices' concurrent edits instead of clobbering.
        var contentChanged = false
        func assign<T: Equatable>(
            _ keyPath: ReferenceWritableKeyPath<StoredProfile, T>, _ value: T
        ) {
            guard self[keyPath: keyPath] != value else { return }
            self[keyPath: keyPath] = value
            contentChanged = true
        }
        func edited<V: Equatable>(_ field: (UserProfile) -> V) -> Bool {
            guard let baseline else { return true }
            return field(baseline) != field(profile)
        }
        if edited(\.name) { assign(\.name, profile.name) }
        if edited(\.memberSince) { assign(\.memberSince, profile.memberSince) }
        if edited(\.healthConnected) { assign(\.healthConnected, profile.healthConnected) }
        if edited(\.hapticFeedbackEnabled) { assign(\.hapticFeedbackEnabled, profile.hapticFeedbackEnabled) }
        if edited(\.doseRemindersEnabled) { assign(\.doseRemindersEnabled, profile.doseRemindersEnabled) }
        if edited(\.biometricLockEnabled) { assign(\.biometricLockEnabled, profile.biometricLockEnabled) }
        if edited(\.goals) { assign(\.goalsData, try sdEncoder.encode(profile.goals)) }
        if edited(\.bodyMetrics) { assign(\.bodyMetricsData, try sdEncoder.encode(profile.bodyMetrics)) }
        if edited(\.avatarImageData) { assign(\.avatarImageData, profile.avatarImageData) }
        if edited(\.bio) { assign(\.bio, profile.bio.isEmpty ? nil : profile.bio) }
        if edited(\.primaryGoal) { assign(\.primaryGoal, profile.primaryGoal) }
        let residual = try sdEncoder.encode(ProfileExtension.residual(of: profile))
        let residualEdited = try baseline.map {
            try sdEncoder.encode(ProfileExtension.residual(of: $0)) != residual
        } ?? true
        var residualWritten = true
        if residualEdited {
            if writeLog?.holdsCleanWrite(extensionData, at: \.extensionData) == true {
                assign(\.extensionData, residual)
                writeLog?.record(residual, encoded: residual, at: \.extensionData)
            } else if holdsUnreadable(ProfileExtension.self, at: \.extensionData, arrays: Self.residualArrays, replacingWith: residual) {
                residualWritten = false
            } else {
                let merged = ProfileColumnCompat.preserving(residual, stored: extensionData, arrays: Self.residualArrays)
                assign(\.extensionData, merged)
                writeLog?.record(merged, encoded: residual, at: \.extensionData)
            }
        }
        let slicesWritten = try writeSlices(from: profile, since: baseline, writeLog: writeLog, assign: { keyPath, value in
            assign(keyPath, value)
        })
        assign(\.singletonKey, Self.canonicalSingletonKey)
        if contentChanged { updatedAt = Date() }
        return residualWritten && slicesWritten
    }

    /// Encodes each split feature area into its own column. A slice equal
    /// to `baseline`'s wasn't edited here and is neither encoded nor
    /// written. On the update path a column this build can't read is left
    /// untouched (returning false), and records a newer build wrote keep
    /// what this build can't represent (`ProfileColumnCompat.preserving`).
    @discardableResult
    private func writeSlices(
        from profile: UserProfile,
        since baseline: UserProfile? = nil,
        writeLog: ProfileColumnWriteLog? = nil,
        assign: ((ReferenceWritableKeyPath<StoredProfile, Data?>, Data?) -> Void)? = nil
    ) throws -> Bool {
        let set: (ReferenceWritableKeyPath<StoredProfile, Data?>, Data?) -> Void =
            assign ?? { self[keyPath: $0] = $1 }
        var wroteAll = true
        func write<T: Codable & Equatable>(
            _ keyPath: ReferenceWritableKeyPath<StoredProfile, Data?>,
            arrays: [ProfileArrayField] = [],
            _ slice: (UserProfile) -> T
        ) throws {
            let value = slice(profile)
            if let baseline, slice(baseline) == value { return }
            let data = try sdEncoder.encode(value)
            guard assign != nil else { return set(keyPath, data) }
            if writeLog?.holdsCleanWrite(self[keyPath: keyPath], at: keyPath) == true {
                set(keyPath, data)
                writeLog?.record(data, encoded: data, at: keyPath)
                return
            }
            if holdsUnreadable(T.self, at: keyPath, arrays: arrays, replacingWith: data) {
                wroteAll = false
                return
            }
            let merged = ProfileColumnCompat.preserving(data, stored: self[keyPath: keyPath], arrays: arrays)
            set(keyPath, merged)
            writeLog?.record(merged, encoded: data, at: keyPath)
        }
        try write(\.mealsData, arrays: Self.mealsArrays) {
            MealsSlice(mealHistory: $0.mealHistory, dailyConsumption: $0.dailyConsumption)
        }
        try write(\.habitsData, arrays: Self.habitsArrays) {
            HabitsSlice(
                habits: $0.habits, habitEntries: $0.habitEntries, lifeReminders: $0.lifeReminders,
                personalGoals: $0.personalGoals, personalGoalLogs: $0.personalGoalLogs
            )
        }
        try write(\.momentumData) {
            MomentumSlice(
                atlasScore: $0.atlasScore,
                atlasLevel: $0.atlasLevel,
                momentumAwardedToday: $0.momentumAwardedToday,
                lastMomentumAwardDay: $0.lastMomentumAwardDay,
                momentumHistory: $0.momentumHistory
            )
        }
        try write(\.weightHistoryData, arrays: Self.weightArrays) { $0.weightHistory }
        try write(\.labsData, arrays: Self.labsArrays) { $0.labHistory }
        try write(\.outcomesData, arrays: Self.outcomesArrays) { $0.outcomeHistory }
        try write(\.foodLibraryData, arrays: Self.foodLibraryArrays) {
            FoodLibrarySlice(
                customFoods: $0.customFoods,
                favoriteFoodIDs: Array($0.favoriteFoodIDs).sorted(),
                favoriteRecipeIDs: Array($0.favoriteRecipeIDs).sorted()
            )
        }
        // Never synced — see `summariesData`.
        set(\.summariesData, nil)
        return wroteAll
    }

    // Record arrays decoded element by element (see `ProfileArrayField`).
    private static var mealsArrays: [ProfileArrayField] { [.of(MealEntry.self, at: "mealHistory")] }
    private static var habitsArrays: [ProfileArrayField] {
        [
            .of(Habit.self, at: "habits"), .of(HabitEntry.self, at: "habitEntries"),
            .of(LifeReminder.self, at: "lifeReminders"),
            .of(PersonalGoal.self, at: "personalGoals"), .of(PersonalGoalLog.self, at: "personalGoalLogs"),
        ]
    }
    private static var weightArrays: [ProfileArrayField] { [.of(WeightEntry.self)] }
    private static var labsArrays: [ProfileArrayField] { [.of(LabValue.self)] }
    private static var outcomesArrays: [ProfileArrayField] { [.of(OutcomeEntry.self)] }
    private static var foodLibraryArrays: [ProfileArrayField] { [.of(CustomFood.self, at: "customFoods")] }
    private static var residualArrays: [ProfileArrayField] {
        [
            .of(Recipe.self, at: "recipes"),
            .of(ProtocolNote.self, at: "protocolNotes"),
            .of(WorkoutEntry.self, at: "workoutHistory"),
            .of(Supplement.self, at: "supplements"),
            .of(Peptide.self, at: "customPeptides"),
        ]
    }

    /// Takes each slice column of `other` that this build can't decode,
    /// where this row holds nothing readable there. Reads treat such a
    /// column as empty, so deleting `other` would destroy it on every
    /// device. False when a column can't move because this row holds
    /// data there too; the caller then keeps `other`.
    func adoptUnreadableColumns(of other: StoredProfile) -> Bool {
        visitUnreadableColumns(of: other, adopting: true)
    }

    /// Whether `adoptUnreadableColumns(of:)` would succeed, without
    /// moving anything.
    func canAdoptUnreadableColumns(of other: StoredProfile) -> Bool {
        visitUnreadableColumns(of: other, adopting: false)
    }

    private func visitUnreadableColumns(of other: StoredProfile, adopting: Bool) -> Bool {
        var adoptedAll = true
        func adopt<T: Decodable & Equatable>(_ keyPath: ReferenceWritableKeyPath<StoredProfile, Data?>, empty: T) {
            guard let theirs = other[keyPath: keyPath],
                  (try? sdDecoder.decode(T.self, from: theirs)) == nil
            else { return }
            let mine = self[keyPath: keyPath]
            if mine == nil || mine.flatMap({ try? sdDecoder.decode(T.self, from: $0) }) == empty {
                if adopting { self[keyPath: keyPath] = theirs }
            } else {
                adoptedAll = false
            }
        }
        adopt(\.mealsData, empty: MealsSlice())
        adopt(\.habitsData, empty: HabitsSlice())
        adopt(\.momentumData, empty: MomentumSlice())
        adopt(\.weightHistoryData, empty: [WeightEntry]())
        adopt(\.labsData, empty: [LabValue]())
        adopt(\.outcomesData, empty: [OutcomeEntry]())
        adopt(\.foodLibraryData, empty: FoodLibrarySlice())
        return adoptedAll
    }

    /// True when the column holds bytes this build can't decode as `T`,
    /// even with its unreadable records left out — corrupt, or reshaped
    /// by a newer build. Reads fall back to empty for such a column, so
    /// writing that empty value back would wipe the data on every
    /// device; the column stays as it is until a build that can read it
    /// saves.
    private func holdsUnreadable<T: Decodable>(
        _ type: T.Type,
        at keyPath: KeyPath<StoredProfile, Data?>,
        arrays: [ProfileArrayField],
        replacingWith data: Data
    ) -> Bool {
        guard let stored = self[keyPath: keyPath], stored != data,
              (try? ProfileColumnCompat.decode(T.self, from: stored, arrays: arrays)) == nil
        else { return false }
        AppLog.swiftData.error(
            "Profile column \(String(describing: T.self), privacy: .public) is unreadable by this build; leaving it untouched"
        )
        return true
    }

    /// Decodes an optional slice column, falling back to the legacy
    /// blob's value when the column is nil (a row written before the
    /// split) and logging — never silently wiping — on corruption.
    private func slice<T: Decodable>(
        _ data: Data?,
        arrays: [ProfileArrayField] = [],
        legacy: @autoclosure () -> T
    ) -> T {
        guard let data else { return legacy() }
        do {
            return try ProfileColumnCompat.decode(T.self, from: data, arrays: arrays)
        } catch {
            AppLog.swiftData.error(
                "Profile slice decode failed (\(String(describing: T.self), privacy: .public)); falling back to legacy blob: \(error.localizedDescription, privacy: .public)"
            )
            return legacy()
        }
    }

    /// True when the stored metrics hold an age without its
    /// `ageRecordedAt`. Every load backfills the stamp with the load
    /// date, so unless the stamp is written back once the age never
    /// advances.
    var bodyMetricsLackAgeStamp: Bool {
        guard let bodyMetricsData,
              let metrics = try? sdDecoder.decode(BodyMetrics.self, from: bodyMetricsData)
        else { return false }
        return metrics.lacksAgeRecordedAt
    }

    /// True when the meal diary column decodes as stored: no record
    /// skipped as unreadable and no fall-back to the legacy blob. A reload
    /// compares diaries only then, so a meal this build can't read never
    /// counts as deleted.
    var mealsDecodeCleanly: Bool {
        if let mealsData {
            return (try? sdDecoder.decode(MealsSlice.self, from: mealsData)) != nil
        }
        guard let extensionData else { return true }
        return (try? sdDecoder.decode(ProfileExtension.self, from: extensionData)) != nil
    }

    func toUserProfile() throws -> UserProfile {
        let goals: [String]
        do {
            goals = try sdDecoder.decode([String].self, from: goalsData)
        } catch {
            // Throwing here made the whole row read as "no profile", and
            // the launch save then wrote a blank profile over it.
            AppLog.swiftData.error("Goals decode failed; falling back to none: \(error.localizedDescription, privacy: .public)")
            goals = []
        }
        let metrics: BodyMetrics
        if let data = bodyMetricsData {
            do {
                metrics = try sdDecoder.decode(BodyMetrics.self, from: data)
            } catch DecodingError.keyNotFound {
                // Legacy payload missing a field added since — expected
                // during migration, so fall back silently.
                metrics = .unspecified
            } catch {
                // Genuine corruption: log so it's diagnosable instead of a
                // silent reset (mirrors the ProfileExtension path below),
                // then fall back so the rest of the profile still loads.
                AppLog.swiftData.error(
                    "BodyMetrics decode failed; falling back to unspecified: \(error.localizedDescription, privacy: .public)"
                )
                metrics = .unspecified
            }
        } else {
            metrics = .unspecified
        }
        let ext: ProfileExtension
        if let data = extensionData {
            do {
                ext = try ProfileColumnCompat.decode(ProfileExtension.self, from: data, arrays: Self.residualArrays)
            } catch {
                // ProfileExtension is the catch-all blob for everything
                // not in the @Model columns (biology config, meal
                // history, lab values, training prefs, …). A silent
                // fallback to `.empty` was disproportionately
                // destructive: any future schema addition that the
                // decoder couldn't tolerate would wipe the user's
                // visible Meals/Biology/Labs data for the session.
                // Log so the issue is diagnosable; the empty fallback
                // still preserves the rest of the profile load.
                AppLog.swiftData.error(
                    "ProfileExtension decode failed; falling back to empty: \(error.localizedDescription, privacy: .public)"
                )
                ext = .empty
            }
        } else {
            ext = .empty
        }
        // Split columns take precedence; a nil column means the row was
        // written before the split, so the legacy blob's value carries
        // through untouched.
        let meals = slice(mealsData, arrays: Self.mealsArrays, legacy: MealsSlice(
            mealHistory: ext.mealHistory, dailyConsumption: ext.dailyConsumption
        ))
        let habitsSlice = slice(habitsData, arrays: Self.habitsArrays, legacy: HabitsSlice(
            habits: ext.habits, habitEntries: ext.habitEntries
        ))
        let momentum = slice(momentumData, legacy: MomentumSlice(
            atlasScore: ext.atlasScore,
            atlasLevel: ext.atlasLevel,
            momentumAwardedToday: ext.momentumAwardedToday,
            lastMomentumAwardDay: ext.lastMomentumAwardDay,
            momentumHistory: ext.momentumHistory
        ))
        let foodLibrary = slice(foodLibraryData, arrays: Self.foodLibraryArrays, legacy: FoodLibrarySlice(
            customFoods: ext.customFoods, favoriteFoodIDs: ext.favoriteFoodIDs
        ))
        return UserProfile(
            name: name,
            goals: goals,
            memberSince: memberSince,
            healthConnected: healthConnected,
            hapticFeedbackEnabled: hapticFeedbackEnabled,
            doseRemindersEnabled: doseRemindersEnabled,
            biometricLockEnabled: biometricLockEnabled,
            bodyMetrics: metrics,
            nutritionTargets: ext.nutritionTargets,
            checklistGoals: ext.checklistGoals,
            emailSubscription: ext.emailSubscription,
            weightHistory: slice(weightHistoryData, arrays: Self.weightArrays, legacy: ext.weightHistory),
            progressPhotoFilenames: ext.progressPhotoFilenames,
            dailyConsumption: meals.dailyConsumption,
            workoutHistory: ext.workoutHistory,
            workoutLegacyMigrationCompleted: ext.workoutLegacyMigrationCompleted,
            avatarImageData: avatarImageData,
            bio: bio ?? "",
            primaryGoal: primaryGoal,
            customFoods: foodLibrary.customFoods,
            favoriteFoodIDs: Set(foodLibrary.favoriteFoodIDs),
            favoriteRecipeIDs: Set(foodLibrary.favoriteRecipeIDs),
            mealHistory: meals.mealHistory,
            healthKitNutritionEnabled: ext.healthKitNutritionEnabled,
            outcomeHistory: slice(outcomesData, arrays: Self.outcomesArrays, legacy: ext.outcomeHistory),
            labHistory: slice(labsData, arrays: Self.labsArrays, legacy: ext.labHistory),
            lastKnownTimezoneIdentifier: ext.lastKnownTimezoneIdentifier,
            streakFreezeDays: Set(ext.streakFreezeDays),
            incompleteDays: Set(ext.incompleteDays),
            recipes: ext.recipes,
            protocolNotes: ext.protocolNotes,
            weeklySummaryEnabled: ext.weeklySummaryEnabled ?? false,
            weeklySummaryOptInConfirmed: ext.weeklySummaryOptInConfirmed,
            weeklySummaries: slice(summariesData, legacy: ext.weeklySummaries ?? [:]),
            biologyConfig: ext.biologyConfig,
            todayLayout: ext.todayLayout,
            trainingPreferences: ext.trainingPreferences,
            goalDate: ext.goalDate,
            goalDateUpdatedAt: ext.goalDateUpdatedAt,
            habits: habitsSlice.habits,
            habitEntries: habitsSlice.habitEntries,
            lifeReminders: habitsSlice.lifeReminders,
            personalGoals: habitsSlice.personalGoals,
            personalGoalLogs: habitsSlice.personalGoalLogs,
            atlasScore: momentum.atlasScore,
            atlasLevel: momentum.atlasLevel,
            momentumAwardedToday: momentum.momentumAwardedToday,
            lastMomentumAwardDay: momentum.lastMomentumAwardDay,
            momentumHistory: momentum.momentumHistory,
            supplements: ext.supplements,
            workoutTypeOverrides: ext.workoutTypeOverrides,
            customPeptides: ext.customPeptides,
            adaptiveTargets: ext.adaptiveTargets,
            minimumDay: ext.minimumDay,
            program: ext.program,
            dietPhase: ext.dietPhase,
            workSchedule: ext.workSchedule,
            healthFacts: ext.healthFacts,
            routinePause: ext.routinePause
        )
    }
}

// MARK: - Records from other builds

/// An array of records inside a profile column, decoded one record at a
/// time so a record this build can't decode — a newer build's enum case,
/// say — hides only itself rather than the whole column. `key` names the
/// array inside the column's object; nil means the column is the array.
struct ProfileArrayField {
    let key: String?
    let decodes: (Data) -> Bool
    let sameValue: (Data, Data) -> Bool

    static func of<Element: Decodable & Equatable>(_: Element.Type, at key: String? = nil) -> ProfileArrayField {
        ProfileArrayField(
            key: key,
            decodes: { (try? sdDecoder.decode(Element.self, from: $0)) != nil },
            sameValue: { lhs, rhs in
                guard let left = try? sdDecoder.decode(Element.self, from: lhs),
                      let right = try? sdDecoder.decode(Element.self, from: rhs)
                else { return false }
                return left == right
            }
        )
    }
}

/// Profile columns whose stored bytes are exactly what this build last
/// encoded, with nothing a newer build or another device wrote kept in
/// them. Such a column is readable and holds no foreign records, so the
/// next save can write over it without decoding it first or merging the
/// stored records back, both of which parse the whole column (a year of
/// meals on every water tap). Any other change to the bytes, such as a
/// CloudKit import, no longer matches and takes the full path.
final class ProfileColumnWriteLog {
    private var cleanBytes: [ReferenceWritableKeyPath<StoredProfile, Data?>: Data] = [:]

    func holdsCleanWrite(_ stored: Data?, at keyPath: ReferenceWritableKeyPath<StoredProfile, Data?>) -> Bool {
        guard let stored, let clean = cleanBytes[keyPath] else { return false }
        return stored == clean
    }

    /// `written` is what went into the column, `encoded` this build's own
    /// encoding; they differ when stored records were kept.
    func record(_ written: Data, encoded: Data, at keyPath: ReferenceWritableKeyPath<StoredProfile, Data?>) {
        cleanBytes[keyPath] = written == encoded ? written : nil
    }
}

/// Lets an older build read and write profile columns a newer build also
/// writes. Reads skip records this build can't decode instead of failing
/// the column; writes keep those records, and keep fields this build
/// doesn't know on records it didn't change, instead of re-encoding them
/// away and syncing the loss to the newer device.
enum ProfileColumnCompat {
    static func decode<T: Decodable>(_ type: T.Type, from data: Data, arrays: [ProfileArrayField]) throws -> T {
        do {
            return try sdDecoder.decode(T.self, from: data)
        } catch {
            guard let readable = droppingUndecodable(data, arrays: arrays) else { throw error }
            AppLog.swiftData.warning("Skipped profile records this build can't read (\(String(describing: T.self), privacy: .public))")
            return try sdDecoder.decode(T.self, from: readable)
        }
    }

    /// `encoded` with each record whose stored copy decodes to the same
    /// value replaced by that stored copy, and with stored records this
    /// build can't decode added back. Returns `encoded` untouched when
    /// nothing needed keeping.
    static func preserving(_ encoded: Data, stored: Data?, arrays: [ProfileArrayField]) -> Data {
        guard let stored, !arrays.isEmpty,
              let storedRoot = try? JSONSerialization.jsonObject(with: stored),
              var root = try? JSONSerialization.jsonObject(with: encoded)
        else { return encoded }
        var kept = false
        for field in arrays {
            guard let fresh = records(in: root, at: field.key),
                  let previous = records(in: storedRoot, at: field.key)
            else { continue }
            let previousByID = Dictionary(
                previous.compactMap { record in id(of: record).map { ($0, record) } },
                uniquingKeysWith: { first, _ in first }
            )
            var merged: [Any] = fresh.map { record in
                guard let recordID = id(of: record), let old = previousByID[recordID],
                      carriesUnknownKeys(old, beyond: record),
                      let oldData = jsonData(of: old), let newData = jsonData(of: record),
                      field.sameValue(oldData, newData)
                else { return record }
                kept = true
                return old
            }
            let freshIDs = Set(fresh.compactMap { id(of: $0) })
            let unreadable = previous.filter { record in
                guard let recordID = id(of: record), !freshIDs.contains(recordID),
                      let recordData = jsonData(of: record)
                else { return false }
                return !field.decodes(recordData)
            }
            if !unreadable.isEmpty {
                merged += unreadable
                kept = true
            }
            root = replacing(field.key, in: root, with: merged)
        }
        guard kept, let output = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) else {
            return encoded
        }
        return output
    }

    private static func droppingUndecodable(_ data: Data, arrays: [ProfileArrayField]) -> Data? {
        guard !arrays.isEmpty, var root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var dropped = false
        for field in arrays {
            guard let all = records(in: root, at: field.key) else { continue }
            let readable = all.filter { record in jsonData(of: record).map(field.decodes) ?? false }
            guard readable.count < all.count else { continue }
            dropped = true
            root = replacing(field.key, in: root, with: readable)
        }
        guard dropped else { return nil }
        return try? JSONSerialization.data(withJSONObject: root)
    }

    private static func records(in root: Any, at key: String?) -> [Any]? {
        guard let key else { return root as? [Any] }
        return (root as? [String: Any])?[key] as? [Any]
    }

    private static func replacing(_ key: String?, in root: Any, with records: [Any]) -> Any {
        guard let key, var object = root as? [String: Any] else { return records }
        object[key] = records
        return object
    }

    private static func id(of record: Any) -> String? {
        (record as? [String: Any])?["id"] as? String
    }

    private static func jsonData(of record: Any) -> Data? {
        guard JSONSerialization.isValidJSONObject(record) else { return nil }
        return try? JSONSerialization.data(withJSONObject: record)
    }

    private static func carriesUnknownKeys(_ old: Any, beyond record: Any) -> Bool {
        guard let old = old as? [String: Any], let record = record as? [String: Any] else { return false }
        return !Set(old.keys).isSubset(of: record.keys)
    }
}

// MARK: - Profile slices

/// Per-feature-area containers for the split `StoredProfile` columns.
/// Each groups only fields that are always edited together, so a
/// CloudKit field-level merge preserves unrelated features edited on
/// another device.
struct MealsSlice: Codable, Equatable {
    var mealHistory: [MealEntry] = []
    var dailyConsumption: [String: DailyConsumption] = [:]
}

struct HabitsSlice: Codable, Equatable {
    var habits: [Habit] = []
    var habitEntries: [HabitEntry] = []
    var lifeReminders: [LifeReminder] = []
    var personalGoals: [PersonalGoal] = []
    var personalGoalLogs: [PersonalGoalLog] = []

    private enum CodingKeys: String, CodingKey {
        case habits, habitEntries, lifeReminders, personalGoals, personalGoalLogs
    }
}

extension HabitsSlice {
    /// Columns written before reminders existed have no `lifeReminders`
    /// key; a strict decode would fail the whole slice and fall back to
    /// the legacy blob's older habits.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        habits = try container.decodeIfPresent([Habit].self, forKey: .habits) ?? []
        habitEntries = try container.decodeIfPresent([HabitEntry].self, forKey: .habitEntries) ?? []
        lifeReminders = try container.decodeIfPresent([LifeReminder].self, forKey: .lifeReminders) ?? []
        personalGoals = try container.decodeIfPresent([PersonalGoal].self, forKey: .personalGoals) ?? []
        personalGoalLogs = try container.decodeIfPresent([PersonalGoalLog].self, forKey: .personalGoalLogs) ?? []
    }
}

struct MomentumSlice: Codable, Equatable {
    var atlasScore: Int = 0
    var atlasLevel: Int = 1
    var momentumAwardedToday: Int = 0
    var lastMomentumAwardDay: Date? = nil
    var momentumHistory: [MomentumDayPoint] = []
}

struct FoodLibrarySlice: Codable, Equatable {
    var customFoods: [CustomFood] = []
    /// `[String]` (sorted) for a deterministic on-disk shape; collapsed
    /// back to `Set<String>` on read.
    var favoriteFoodIDs: [String] = []
    var favoriteRecipeIDs: [String] = []

    private enum CodingKeys: String, CodingKey {
        case customFoods, favoriteFoodIDs, favoriteRecipeIDs
    }
}

extension FoodLibrarySlice {
    /// Columns written before recipe favourites existed have no
    /// `favoriteRecipeIDs` key; a strict decode would fail the whole
    /// slice and fall back to the legacy blob's older custom foods.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        customFoods = try container.decodeIfPresent([CustomFood].self, forKey: .customFoods) ?? []
        favoriteFoodIDs = try container.decodeIfPresent([String].self, forKey: .favoriteFoodIDs) ?? []
        favoriteRecipeIDs = try container.decodeIfPresent([String].self, forKey: .favoriteRecipeIDs) ?? []
    }
}

/// Sidecar blob persisted on `StoredProfile.extensionData`. Holds the
/// long-tail Lifestyle / onboarding fields so we can add new ones without
/// migrating the SwiftData schema each time.
///
/// All fields default to nil / empty so a freshly-introduced blob that
/// omits a future field still decodes against an older build (Swift's
/// synthesized `init(from:)` skips missing keys when the property has a
/// default value).
private struct ProfileExtension: Codable {
    var nutritionTargets: NutritionTargets? = nil
    /// Today's checklist water goal and counted meals; nil keeps the defaults.
    var checklistGoals: DailyChecklistGoals? = nil
    var emailSubscription: EmailSubscription? = nil
    var weightHistory: [WeightEntry] = []
    var progressPhotoFilenames: [String] = []
    var dailyConsumption: [String: DailyConsumption] = [:]
    var workoutHistory: [WorkoutEntry] = []
    var workoutLegacyMigrationCompleted: Bool = false
    var customFoods: [CustomFood] = []
    /// Encoded as `[String]` so the round-trip JSON has a deterministic
    /// shape (Set has no ordering guarantee). The accessor on
    /// `toUserProfile()` collapses back to `Set<String>`.
    var favoriteFoodIDs: [String] = []
    var mealHistory: [MealEntry] = []
    /// Read-only legacy: the toggle is device-local now
    /// (`HealthSyncSettings.nutritionEnabledKey`), since Health
    /// permission is granted per device. Still carried through
    /// `residual(of:)` so a later-upgrading device seeds from the
    /// value the user chose before the split.
    var healthKitNutritionEnabled: Bool = false
    var outcomeHistory: [OutcomeEntry] = []
    var labHistory: [LabValue] = []
    var lastKnownTimezoneIdentifier: String?
    /// Encoded as `[String]` so the on-disk JSON has a
    /// deterministic shape; `toUserProfile` collapses back to Set.
    var streakFreezeDays: [String] = []
    /// Days marked "something's missing", sorted like `streakFreezeDays`.
    var incompleteDays: [String] = []
    var recipes: [Recipe] = []
    var protocolNotes: [ProtocolNote] = []
    /// Biology tab preferences — defaults to `.default` so a
    /// profile encoded by an older build (no biologyConfig field)
    /// decodes against this struct's synthesized init(from:)
    /// without losing other fields.
    var biologyConfig: BiologyConfig = .default
    /// Today screen arrangement. Defaults so older blobs decode.
    var todayLayout: TodayLayout = .default
    /// Training prefs from the redesigned onboarding. Optional so
    /// pre-pivot blobs decode cleanly and `toUserProfile` leaves the
    /// profile field nil for older accounts.
    var trainingPreferences: TrainingPreferences? = nil
    /// Pre-existing UserProfile fields that were missing from the
    /// sidecar — every prior save/load dropped these silently. Both
    /// optional so older blobs decode (default-off for the toggle,
    /// empty dict for the cache) without a migration. `weeklySummaries`
    /// is read-only legacy: the cache lives in `WeeklySummaryLocalStore`.
    var weeklySummaryEnabled: Bool? = nil
    var weeklySummaryOptInConfirmed: Bool = false
    var weeklySummaries: [String: WeeklySummary]? = nil
    /// User-committed goal completion date from the onboarding "By
    /// when?" step. Optional so older sidecar blobs decode cleanly.
    var goalDate: Date? = nil
    /// When the goal date was last set or cleared; drives the merge.
    var goalDateUpdatedAt: Date? = nil
    /// User-defined habits surfaced on Home. Optional in encoded form
    /// (defaults to empty) so legacy sidecar blobs decode cleanly.
    var habits: [Habit] = []
    var habitEntries: [HabitEntry] = []
    /// Atlas Score / momentum state. Zero-defaulted (level 1) so older
    /// sidecar blobs decode cleanly — an existing user simply starts the
    /// score at 0 and earns from their next logged action.
    var atlasScore: Int = 0
    var atlasLevel: Int = 1
    var momentumAwardedToday: Int = 0
    var lastMomentumAwardDay: Date? = nil
    var momentumHistory: [MomentumDayPoint] = []
    /// Daily supplements and their taken days. Small and rarely edited on
    /// two devices at once, so it rides the residual blob rather than a
    /// column of its own — a new column would mean a CloudKit schema deploy.
    var supplements: [Supplement] = []
    /// Types picked for Apple Health workouts; small and rarely edited, so
    /// it rides this blob like `supplements` rather than a new column.
    var workoutTypeOverrides: [String: String] = [:]
    /// The user's own peptide-library compounds, here for the same reason
    /// as `supplements`: syncing them needs no new column.
    var customPeptides: [Peptide] = []
    /// The adaptive-targets switch, beside the `nutritionTargets` it moves.
    var adaptiveTargets: AdaptiveTargetsSetting? = nil
    /// The minimum day: small and edited on one phone, so it rides this
    /// blob rather than a new column.
    var minimumDay: MinimumDay? = nil
    /// The training period's start and length, likewise small.
    var program: ProgramPlan? = nil
    /// Lose, gain or maintain and the weekly rate, likewise small.
    var dietPhase: DietPhase? = nil
    /// The work hours, likewise small.
    var workSchedule: WorkSchedule? = nil
    /// Diet, pregnancy and interacting medicines, likewise small.
    var healthFacts: HealthFacts? = nil
    /// The sick, travel or time-off pause, likewise small.
    var routinePause: RoutinePause? = nil

    static let empty = ProfileExtension()

    init() {}

    /// Missing-key-tolerant decoding. The synthesized `init(from:)`
    /// throws on any absent non-optional key, so a blob written by an
    /// older build (or one that predates a newly added field) failed
    /// wholesale and fell back to `.empty` — wiping every blob-backed
    /// surface for the session. Each field decodes independently and
    /// falls back to its default; a present-but-corrupt value still
    /// throws, so genuine corruption stays detectable upstream.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nutritionTargets = try c.decodeIfPresent(NutritionTargets.self, forKey: .nutritionTargets)
        checklistGoals = try c.decodeIfPresent(DailyChecklistGoals.self, forKey: .checklistGoals)
        emailSubscription = try c.decodeIfPresent(EmailSubscription.self, forKey: .emailSubscription)
        weightHistory = try c.decodeIfPresent([WeightEntry].self, forKey: .weightHistory) ?? []
        progressPhotoFilenames = try c.decodeIfPresent([String].self, forKey: .progressPhotoFilenames) ?? []
        dailyConsumption = try c.decodeIfPresent([String: DailyConsumption].self, forKey: .dailyConsumption) ?? [:]
        workoutHistory = try c.decodeIfPresent([WorkoutEntry].self, forKey: .workoutHistory) ?? []
        workoutLegacyMigrationCompleted = try c.decodeIfPresent(Bool.self, forKey: .workoutLegacyMigrationCompleted) ?? false
        customFoods = try c.decodeIfPresent([CustomFood].self, forKey: .customFoods) ?? []
        favoriteFoodIDs = try c.decodeIfPresent([String].self, forKey: .favoriteFoodIDs) ?? []
        mealHistory = try c.decodeIfPresent([MealEntry].self, forKey: .mealHistory) ?? []
        healthKitNutritionEnabled = try c.decodeIfPresent(Bool.self, forKey: .healthKitNutritionEnabled) ?? false
        outcomeHistory = try c.decodeIfPresent([OutcomeEntry].self, forKey: .outcomeHistory) ?? []
        labHistory = try c.decodeIfPresent([LabValue].self, forKey: .labHistory) ?? []
        lastKnownTimezoneIdentifier = try c.decodeIfPresent(String.self, forKey: .lastKnownTimezoneIdentifier)
        streakFreezeDays = try c.decodeIfPresent([String].self, forKey: .streakFreezeDays) ?? []
        incompleteDays = try c.decodeIfPresent([String].self, forKey: .incompleteDays) ?? []
        recipes = try c.decodeIfPresent([Recipe].self, forKey: .recipes) ?? []
        protocolNotes = try c.decodeIfPresent([ProtocolNote].self, forKey: .protocolNotes) ?? []
        biologyConfig = try c.decodeIfPresent(BiologyConfig.self, forKey: .biologyConfig) ?? .default
        todayLayout = try c.decodeIfPresent(TodayLayout.self, forKey: .todayLayout) ?? .default
        trainingPreferences = try c.decodeIfPresent(TrainingPreferences.self, forKey: .trainingPreferences)
        weeklySummaryEnabled = try c.decodeIfPresent(Bool.self, forKey: .weeklySummaryEnabled)
        weeklySummaryOptInConfirmed = try c.decodeIfPresent(Bool.self, forKey: .weeklySummaryOptInConfirmed) ?? false
        weeklySummaries = try c.decodeIfPresent([String: WeeklySummary].self, forKey: .weeklySummaries)
        goalDate = try c.decodeIfPresent(Date.self, forKey: .goalDate)
        goalDateUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .goalDateUpdatedAt)
        habits = try c.decodeIfPresent([Habit].self, forKey: .habits) ?? []
        habitEntries = try c.decodeIfPresent([HabitEntry].self, forKey: .habitEntries) ?? []
        atlasScore = try c.decodeIfPresent(Int.self, forKey: .atlasScore) ?? 0
        atlasLevel = try c.decodeIfPresent(Int.self, forKey: .atlasLevel) ?? 1
        momentumAwardedToday = try c.decodeIfPresent(Int.self, forKey: .momentumAwardedToday) ?? 0
        lastMomentumAwardDay = try c.decodeIfPresent(Date.self, forKey: .lastMomentumAwardDay)
        momentumHistory = try c.decodeIfPresent([MomentumDayPoint].self, forKey: .momentumHistory) ?? []
        supplements = try c.decodeIfPresent([Supplement].self, forKey: .supplements) ?? []
        workoutTypeOverrides = try c.decodeIfPresent([String: String].self, forKey: .workoutTypeOverrides) ?? [:]
        customPeptides = try c.decodeIfPresent([Peptide].self, forKey: .customPeptides) ?? []
        adaptiveTargets = try c.decodeIfPresent(AdaptiveTargetsSetting.self, forKey: .adaptiveTargets)
        // A newer build may add a case to these enums; an unreadable one
        // becomes nil here instead of emptying the whole blob.
        minimumDay = try? c.decodeIfPresent(MinimumDay.self, forKey: .minimumDay)
        program = try? c.decodeIfPresent(ProgramPlan.self, forKey: .program)
        dietPhase = try? c.decodeIfPresent(DietPhase.self, forKey: .dietPhase)
        workSchedule = try? c.decodeIfPresent(WorkSchedule.self, forKey: .workSchedule)
        healthFacts = try? c.decodeIfPresent(HealthFacts.self, forKey: .healthFacts)
        routinePause = try? c.decodeIfPresent(RoutinePause.self, forKey: .routinePause)
    }

    /// Snapshot of everything that still lives in the blob. The split
    /// areas (meals, habits, momentum, weight, labs, outcomes, food
    /// library, weekly summaries) are deliberately left at their
    /// defaults — their canonical home is the dedicated `StoredProfile`
    /// columns, and duplicating them here would resurrect the whole-
    /// blob conflict this split exists to remove. Reads still honour a
    /// legacy blob that carries them (rows written before the split).
    static func residual(of profile: UserProfile) -> ProfileExtension {
        var ext = ProfileExtension()
        ext.nutritionTargets = profile.nutritionTargets
        ext.checklistGoals = profile.checklistGoals
        ext.emailSubscription = profile.emailSubscription
        ext.progressPhotoFilenames = profile.progressPhotoFilenames
        ext.workoutHistory = profile.workoutHistory
        ext.healthKitNutritionEnabled = profile.healthKitNutritionEnabled
        ext.workoutLegacyMigrationCompleted = profile.workoutLegacyMigrationCompleted
        ext.lastKnownTimezoneIdentifier = profile.lastKnownTimezoneIdentifier
        ext.streakFreezeDays = Array(profile.streakFreezeDays).sorted()
        ext.incompleteDays = Array(profile.incompleteDays).sorted()
        ext.recipes = profile.recipes
        ext.protocolNotes = profile.protocolNotes
        ext.biologyConfig = profile.biologyConfig
        ext.todayLayout = profile.todayLayout
        ext.trainingPreferences = profile.trainingPreferences
        ext.weeklySummaryEnabled = profile.weeklySummaryEnabled
        ext.weeklySummaryOptInConfirmed = profile.weeklySummaryOptInConfirmed
        ext.goalDate = profile.goalDate
        ext.goalDateUpdatedAt = profile.goalDateUpdatedAt
        ext.supplements = profile.supplements
        ext.workoutTypeOverrides = profile.workoutTypeOverrides
        ext.customPeptides = profile.customPeptides
        ext.adaptiveTargets = profile.adaptiveTargets
        ext.minimumDay = profile.minimumDay
        ext.program = profile.program
        ext.dietPhase = profile.dietPhase
        ext.workSchedule = profile.workSchedule
        ext.healthFacts = profile.healthFacts
        ext.routinePause = profile.routinePause
        return ext
    }
}
