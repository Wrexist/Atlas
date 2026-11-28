import Foundation
import ActivityKit
import BackgroundTasks
import SwiftUI
import UIKit

/// Roadmap v2.5.3 — Live Activity controller for in-progress dose
/// windows. Starts an activity when a scheduled dose enters its
/// "active window" (default: 30 min before doseTime → 90 min after);
/// pushes a `.completed = true` update when the user logs the dose;
/// ends the activity once the window passes or the user logs.
///
/// Lives in the iOS app target only (not the widget) since it relies
/// on `Activity<…>.request(...)` which requires app authorisation.
@MainActor
final class DoseLiveActivityService {
    static let shared = DoseLiveActivityService()

    /// Earliest the activity is started before the dose's scheduled
    /// time. 30 minutes is generous enough that morning doses surface
    /// during a coffee-and-glance moment without spamming the user
    /// with banners hours ahead.
    private static let startLeadMinutes: Int = 30
    /// Latest the activity stays alive after the scheduled time
    /// before being auto-dismissed. 90 minutes covers "took it but
    /// didn't open the app" without leaving stale activities for
    /// hours. Also where `DoseWindowAttributes` closes the window.
    private static let stalenessMinutes = DoseWindowAttributes.ContentState.windowCloseMinutes

    /// Background refresh that ends an unlogged dose's activity once its
    /// window closes. Without it nothing ends the card until the user
    /// opens Atlas, and it sits on Late with a Log button for hours.
    /// Listed under `BGTaskSchedulerPermittedIdentifiers`.
    nonisolated static let windowCloseTaskIdentifier = "com.peptidesai.app.doseWindowClose"

    private init() {}

    // MARK: - Public surface

    /// Reconciles the user's open Activities against `entries`, one per
    /// dose slot (every peptide a protocol doses at the same minute, as
    /// one dose reminder covers them). Starts an activity for any slot
    /// with a dose in the active window and none open, moves an open
    /// activity's countdown when its slot was rescheduled, and ends
    /// activities whose slots are no longer in the window, lost or
    /// gained an entry, or had a peptide or dose edited (static
    /// attributes can't be updated, so those restart).
    /// Ending runs even with Live Activities switched off, so a card
    /// left up when the user disabled them still clears. Call on app
    /// foreground + after every entry mutation. Returns the end
    /// requests, for a background run that must not finish first.
    @discardableResult
    func reconcile(entries: [ProtocolEntry]) -> [Task<Void, Never>] {
        let now = Date()
        let inWindow = entries.filter { entry in
            Self.isInActiveWindow(entry, at: now)
        }
        let slots = Self.openSlots(in: entries, at: now)

        var matchedSlots = Set<Int>()
        var ends: [Task<Void, Never>] = []
        // An ended activity still showing its Logged badge already has a
        // system-owned dismissal; ending it again would cut the badge.
        for activity in Activity<DoseWindowAttributes>.activities
        where [.active, .stale].contains(activity.activityState) {
            guard let index = slots.firstIndex(where: { Self.attributesMatch(activity.attributes, $0) }),
                  matchedSlots.insert(index).inserted else {
                ends.append(Task { await activity.end(nil, dismissalPolicy: .immediate) })
                continue
            }
            // Status is read from the clock at draw time, and the only
            // scheduled redraw is the late boundary, so the due-now beat
            // shows only if something redraws inside it: this pass does
            // whenever the app happens to run then.
            let state = Self.initialState(for: slots[index])
            if activity.content.state.doseTime != state.doseTime
                || activity.content.state.status(at: now) == .dueNow {
                Task { await activity.update(ActivityContent(state: state, staleDate: state.lateBoundary)) }
            }
        }
        // Nothing to end when Live Activities are off; the pass above
        // already cleared any left over.
        scheduleWindowCloseRefresh(for: areLiveActivitiesEnabled ? inWindow : [], now: now)

        // Start activities for in-window entries that don't have one
        // yet. A start the system refuses is logged by `startActivity`.
        guard areLiveActivitiesEnabled else { return ends }
        for (index, slot) in slots.enumerated() where !matchedSlots.contains(index) {
            startActivity(for: slot)
        }
        return ends
    }

    /// Ends the activity of the slot holding `entryId` on its
    /// `completed = true` state. Call once every dose in the slot is
    /// logged. The system keeps the "Logged" badge up briefly, then
    /// dismisses it — no app-side timer, so it clears even if the app
    /// is suspended.
    func markCompleted(_ entryId: UUID) {
        guard areLiveActivitiesEnabled else { return }
        // An activity already ended with its Logged badge stays listed
        // until dismissal; skip it so a log, undo, log sequence ends the
        // live one started by the undo.
        guard let activity = Activity<DoseWindowAttributes>.activities.first(where: {
            $0.attributes.entryIds.contains(entryId) && [.active, .stale].contains($0.activityState)
        }) else { return }

        let currentState = activity.content.state
        // Preserve a loggedAt set by the widget intent if one is
        // already on the state — that timestamp is closer to the
        // user's actual tap than the app's wake time.
        let updated = DoseWindowAttributes.ContentState(
            doseTime: currentState.doseTime,
            windowStart: currentState.windowStart,
            completed: true,
            loggedAt: currentState.loggedAt ?? Date()
        )
        let dismissAt = Date().addingTimeInterval(DoseWindowAttributes.ContentState.loggedBadgeSeconds)
        Task {
            await activity.end(
                ActivityContent(state: updated, staleDate: nil),
                dismissalPolicy: .after(dismissAt)
            )
        }
    }

    /// End every open activity. Used on logout / data reset paths.
    func endAll() {
        for activity in Activity<DoseWindowAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    // MARK: - Internals

    /// Asks for a background refresh just after the earliest open window
    /// closes, replacing any earlier request; cancels it when no window
    /// is open. Best effort: iOS decides when, or whether, it runs.
    private func scheduleWindowCloseRefresh(for inWindow: [ProtocolEntry], now: Date) {
        let scheduler = BGTaskScheduler.shared
        guard let closesAt = inWindow.compactMap({ Self.windowEnd(of: $0) }).min() else {
            scheduler.cancel(taskRequestWithIdentifier: Self.windowCloseTaskIdentifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.windowCloseTaskIdentifier)
        // A minute past the close, so the pass sees the entry outside it.
        request.earliestBeginDate = max(now, closesAt).addingTimeInterval(60)
        do {
            try scheduler.submit(request)
        } catch {
            AppLog.live.error("Window-close refresh not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func windowEnd(of entry: ProtocolEntry) -> Date? {
        Calendar.current.date(byAdding: .minute, value: stalenessMinutes, to: entry.date)
    }

    private var areLiveActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    private func startActivity(for slot: [ProtocolEntry]) {
        guard let first = slot.first else { return }
        let palette = VialPalette.colors(for: first.peptide.name, category: first.peptide.category)
        let attributes = Self.attributes(for: slot, tintHex: Self.hex(of: palette.fill))
        let initialState = Self.initialState(for: slot)
        do {
            _ = try Activity<DoseWindowAttributes>.request(
                attributes: attributes,
                content: ActivityContent(state: initialState, staleDate: initialState.lateBoundary),
                pushType: nil
            )
        } catch {
            // Authorisation revoked, system limit hit, etc — log but
            // don't propagate. The next reconcile pass tries again.
            AppLog.live.error("Live Activity start failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The slot's entries share a minute; the earliest stands for it.
    private static func initialState(for slot: [ProtocolEntry]) -> DoseWindowAttributes.ContentState {
        let doseTime = slot.map(\.date).min() ?? Date()
        let windowStart = Calendar.current.date(
            byAdding: .minute,
            value: -startLeadMinutes,
            to: doseTime
        ) ?? doseTime
        return DoseWindowAttributes.ContentState(
            doseTime: doseTime,
            windowStart: windowStart,
            completed: slot.allSatisfy(\.completed)
        )
    }

    /// Dose slots with a dose still open in its window, each with every
    /// entry its protocol doses at that minute, logged ones included, so
    /// logging one of them in the app leaves the card as it is. Entries
    /// are in display order, by peptide name.
    static func openSlots(in entries: [ProtocolEntry], at now: Date, calendar: Calendar = .current) -> [[ProtocolEntry]] {
        func slotKey(_ entry: ProtocolEntry) -> String {
            NotificationService.doseSlotKey(protocolID: entry.protocolId, date: entry.date, calendar: calendar)
        }
        let openKeys = Set(entries.filter { isInActiveWindow($0, at: now) }.map(slotKey))
        let grouped = Dictionary(grouping: entries.filter { openKeys.contains(slotKey($0)) }, by: slotKey)
        return grouped.keys.sorted().compactMap { key in
            grouped[key]?.sorted { ($0.peptide.name, $0.id.uuidString) < ($1.peptide.name, $1.id.uuidString) }
        }
    }

    /// One card for the slot: a single dose reads as before, several
    /// join their abbreviations and doses in display order.
    static func attributes(for slot: [ProtocolEntry], tintHex: UInt) -> DoseWindowAttributes {
        let abbreviations = slot.map(\.peptide.abbreviation).joined(separator: " · ")
        return DoseWindowAttributes(
            entryIds: slot.map(\.id),
            peptideAbbreviation: abbreviations,
            peptideName: slot.count == 1 ? slot[0].peptide.name : abbreviations,
            doseDisplay: slot.map(\.dose).filter { !$0.isEmpty }.joined(separator: " · "),
            tintHex: tintHex
        )
    }

    /// Whether an open activity still describes `slot`: the same entries
    /// with the same peptides and doses. The tint is left out: it is
    /// derived from the peptide, and resolving it against the current
    /// trait collection could differ between passes and restart the
    /// activity for nothing.
    static func attributesMatch(_ attributes: DoseWindowAttributes, _ slot: [ProtocolEntry]) -> Bool {
        let expected = Self.attributes(for: slot, tintHex: attributes.tintHex)
        return attributes.entryIds.sorted { $0.uuidString < $1.uuidString }
                == expected.entryIds.sorted { $0.uuidString < $1.uuidString }
            && attributes.peptideAbbreviation == expected.peptideAbbreviation
            && attributes.peptideName == expected.peptideName
            && attributes.doseDisplay == expected.doseDisplay
    }

    /// Pure window math — internal (not private) so the unit tests
    /// can pin the boundaries without ActivityKit in the loop.
    static func isInActiveWindow(_ entry: ProtocolEntry, at now: Date) -> Bool {
        guard !entry.completed else { return false }
        let windowStart = Calendar.current.date(byAdding: .minute, value: -startLeadMinutes, to: entry.date) ?? entry.date
        let windowClose = Self.windowEnd(of: entry) ?? entry.date
        return now >= windowStart && now <= windowClose
    }

    /// Extracts a packed RGB UInt from a SwiftUI Color so the widget
    /// (which can't depend on VialPalette) can rebuild it. The widget
    /// only ever consumes the bytes — no further math — so this is a
    /// safe round-trip on the basic sRGB range we use.
    static func hex(of color: SwiftUI.Color) -> UInt {
        // SwiftUI.Color.cgColor returns nil for asset-catalog colors
        // and any color resolved through a dynamic trait — including
        // most of the brand palette that `VialPalette` may return.
        // Resolve through `UIColor` first so an asset-catalog color
        // gets concretely sampled against the current trait
        // collection. Falls back to the brand purple if even that
        // path fails (e.g. an invalid color in a preview).
        let uiColor = UIColor(color).resolvedColor(with: .current)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let ok = uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        if !ok {
            // Non-RGB color space (extremely rare for asset entries) —
            // fall back to brand purple rather than mis-sampling.
            r = 0.31; g = 0.27; b = 0.90
        }
        let rByte = UInt(max(0, min(1, r)) * 255)
        let gByte = UInt(max(0, min(1, g)) * 255)
        let bByte = UInt(max(0, min(1, b)) * 255)
        return (rByte << 16) | (gByte << 8) | bByte
    }
}

