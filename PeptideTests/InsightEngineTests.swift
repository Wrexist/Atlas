import XCTest
@testable import Peptide

final class InsightEngineTests: XCTestCase {

    // MARK: - Helpers

    /// Entries and the protocol they belong to must share an ID: streak
    /// math counts only entries whose protocol is still active, so an
    /// orphaned entry contributes nothing.
    private static let protocolID = UUID()

    private func makeEntry(daysAgo: Double, completed: Bool, weekday: Int? = nil) -> ProtocolEntry {
        let date: Date
        if let weekday {
            // Search back from midnight so the entry never lands on today:
            // the engine skips today's not-yet-done doses, which made the
            // pattern test fail whenever CI ran on its weekday.
            let calendar = Calendar.current
            var components = DateComponents()
            components.weekday = weekday == 7 ? 1 : weekday + 1
            components.hour = 10
            let startOfToday = calendar.startOfDay(for: Date())
            let latest = calendar.nextDate(after: startOfToday, matching: components, matchingPolicy: .previousTimePreservingSmallerComponents, direction: .backward) ?? startOfToday
            date = calendar.date(byAdding: .day, value: -Int(daysAgo), to: latest) ?? latest
        } else {
            date = Date().addingTimeInterval(-daysAgo * 86400)
        }
        return ProtocolEntry(
            id: UUID(),
            protocolId: Self.protocolID,
            peptide: MockPeptides.bpc157,
            date: date,
            dose: "250mcg",
            notes: "",
            completed: completed
        )
    }

    private func makeProtocol(status: ProtocolStatus = .active) -> PeptideProtocol {
        PeptideProtocol(
            id: Self.protocolID,
            name: "Test",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: Date().addingTimeInterval(-30 * 86400),
            status: status,
            notes: ""
        )
    }

    // MARK: - calculateStreak

    func test_calculateStreak_emptyEntries_returnsZero() {
        let insights = InsightEngine.generateInsights(from: [], protocols: [])
        XCTAssertFalse(insights.contains { $0.title.contains("streak") || $0.title.contains("Streak") || $0.title.contains("consistency") })
    }

    func test_generateInsights_sevenDayStreak_returnsStrongStreak() {
        var entries: [ProtocolEntry] = []
        for i in 0..<7 {
            entries.append(makeEntry(daysAgo: Double(i), completed: true))
        }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol()])
        XCTAssertTrue(insights.contains { $0.title == "Strong streak!" })
    }

    func test_generateInsights_thirtyDayStreak_returnsIncredibleConsistency() {
        var entries: [ProtocolEntry] = []
        for i in 0..<30 {
            entries.append(makeEntry(daysAgo: Double(i), completed: true))
        }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol()])
        XCTAssertTrue(insights.contains { $0.title == "Incredible consistency!" })
    }

    func test_generateInsights_sixDayStreak_noStreakInsight() {
        var entries: [ProtocolEntry] = []
        for i in 0..<6 {
            entries.append(makeEntry(daysAgo: Double(i), completed: true))
        }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol()])
        XCTAssertFalse(insights.contains { $0.title == "Strong streak!" || $0.title == "Incredible consistency!" })
    }

    // MARK: - Evening miss rate

    func test_generateInsights_highEveningMissRate_returnsEveningWarning() {
        var entries: [ProtocolEntry] = []
        for i in 0..<10 {
            let date = Date().addingTimeInterval(-(Double(i) * 86400 + 3600))
            let hour = 19
            let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
            var dc = components
            dc.hour = hour
            dc.minute = 0
            let eveningDate = Calendar.current.date(from: dc) ?? date
            entries.append(ProtocolEntry(
                id: UUID(), protocolId: Self.protocolID, peptide: MockPeptides.bpc157,
                date: eveningDate, dose: "250mcg", notes: "", completed: i >= 4
            ))
        }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol()])
        XCTAssertTrue(insights.contains { $0.title == "Evening doses need attention" })
    }

    // MARK: - Protocol count warning

    func test_generateInsights_threeActiveProtocols_returnsManyProtocolsWarning() {
        let protocols = [makeProtocol(), makeProtocol(), makeProtocol()]
        let insights = InsightEngine.generateInsights(from: [], protocols: protocols)
        XCTAssertTrue(insights.contains { $0.title == "Many active protocols" })
    }

    func test_generateInsights_manyProtocols_saysAdherenceNotCompliance() {
        let protocols = [makeProtocol(), makeProtocol(), makeProtocol()]
        let insight = InsightEngine.generateInsights(from: [], protocols: protocols)
            .first { $0.title == "Many active protocols" }
        XCTAssertEqual(insight?.description, "Running 3 protocols. Consider focusing on fewer for better adherence.")
    }

    func test_generateInsights_twoActiveProtocols_noProtocolWarning() {
        let protocols = [makeProtocol(), makeProtocol()]
        let insights = InsightEngine.generateInsights(from: [], protocols: protocols)
        XCTAssertFalse(insights.contains { $0.title == "Many active protocols" })
    }

    func test_generateInsights_threeProtocolsOneInactive_noProtocolWarning() {
        let protocols = [makeProtocol(status: .active), makeProtocol(status: .active), makeProtocol(status: .completed)]
        let insights = InsightEngine.generateInsights(from: [], protocols: protocols)
        XCTAssertFalse(insights.contains { $0.title == "Many active protocols" })
    }

    // MARK: - Dose milestones

    func test_generateInsights_exactlyFiftyDoses_returnsMilestoneInsight() {
        let entries = (0..<50).map { _ in makeEntry(daysAgo: 1, completed: true) }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [])
        XCTAssertTrue(insights.contains { $0.title == "Milestone reached!" && $0.description.contains("50") })
    }

    func test_generateInsights_exactlyOneHundredDoses_returnsMilestoneInsight() {
        let entries = (0..<100).map { _ in makeEntry(daysAgo: 1, completed: true) }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [])
        XCTAssertTrue(insights.contains { $0.title == "Milestone reached!" && $0.description.contains("100") })
    }

    func test_generateInsights_onlyCountsCompletedForMilestone() {
        var entries = (0..<49).map { _ in makeEntry(daysAgo: 1, completed: true) }
        entries.append(makeEntry(daysAgo: 1, completed: false))
        let insights = InsightEngine.generateInsights(from: entries, protocols: [])
        XCTAssertFalse(insights.contains { $0.title == "Milestone reached!" })
    }

    // MARK: - Compliance trend

    func test_generateInsights_improvingCompliance_returnsPositiveInsight() {
        var entries: [ProtocolEntry] = []
        // Last 7 days: all completed (100%)
        for i in 0..<7 {
            entries.append(makeEntry(daysAgo: Double(i), completed: true))
        }
        // Days 8–30: mostly missed (20%)
        for i in 8..<30 {
            entries.append(makeEntry(daysAgo: Double(i), completed: i % 5 == 0))
        }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol()])
        XCTAssertTrue(insights.contains { $0.title == "Adherence improving" })
    }

    func test_generateInsights_decliningCompliance_returnsWarningInsight() {
        var entries: [ProtocolEntry] = []
        // Last 7 days: all missed (0%)
        for i in 0..<7 {
            entries.append(makeEntry(daysAgo: Double(i), completed: false))
        }
        // Days 8–30: all completed (100%)
        for i in 8..<30 {
            entries.append(makeEntry(daysAgo: Double(i), completed: true))
        }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol()])
        XCTAssertTrue(insights.contains { $0.title == "Adherence dipping" })
    }

    func test_generateInsights_morningWithPendingEveningDose_doesNotReportDip() {
        let calendar = Calendar.current
        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!
        func entry(daysAgo: Int, hour: Int, completed: Bool) -> ProtocolEntry {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: morning)!
            return ProtocolEntry(
                id: UUID(), protocolId: Self.protocolID, peptide: MockPeptides.bpc157,
                date: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!,
                dose: "250mcg", notes: "", completed: completed
            )
        }
        // Every past dose taken; today's morning dose taken, three later
        // doses not due yet.
        var entries = (1..<30).map { entry(daysAgo: $0, hour: 8, completed: true) }
        entries.append(entry(daysAgo: 0, hour: 8, completed: true))
        entries += [13, 18, 21].map { entry(daysAgo: 0, hour: $0, completed: false) }

        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol()], now: morning)

        XCTAssertFalse(insights.contains { $0.title == "Adherence dipping" })
    }

    func test_generateInsights_pausedProtocolMisses_doNotReportDip() {
        var entries = (0..<7).map { makeEntry(daysAgo: Double($0) + 1, completed: false) }
        entries += (8..<30).map { makeEntry(daysAgo: Double($0), completed: true) }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol(status: .paused)])
        XCTAssertFalse(insights.contains { $0.title == "Adherence dipping" })
    }

    // MARK: - Empty / no crash

    func test_generateInsights_emptyEverything_returnsEmpty() {
        let insights = InsightEngine.generateInsights(from: [], protocols: [])
        XCTAssertTrue(insights.isEmpty)
    }

    // MARK: - Day-of-week pattern

    /// When more than 30% of entries on a specific weekday are missed, the
    /// engine should surface the "Pattern detected" insight naming that day.
    func test_generateInsights_consistentMissOnSpecificWeekday_returnsPatternInsight() {
        var entries: [ProtocolEntry] = []
        // 10 Wednesday entries, 7 missed (70% miss rate)
        for i in 0..<10 {
            entries.append(makeEntry(daysAgo: Double(i * 7), completed: i < 3, weekday: 3))
        }
        // Other days are clean (full compliance) so Wednesday is the clear outlier
        for weekday in [1, 2, 4, 5] {
            for i in 0..<5 {
                entries.append(makeEntry(daysAgo: Double(i * 7), completed: true, weekday: weekday))
            }
        }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol()])
        XCTAssertTrue(insights.contains { $0.title == "Pattern detected" })
    }

    /// Below the 30% miss threshold, no pattern warning fires.
    func test_generateInsights_lowMissRate_noPatternInsight() {
        var entries: [ProtocolEntry] = []
        for weekday in 1...5 {
            for i in 0..<10 {
                entries.append(makeEntry(daysAgo: Double(i * 7), completed: i != 0, weekday: weekday))
            }
        }
        let insights = InsightEngine.generateInsights(from: entries, protocols: [makeProtocol()])
        XCTAssertFalse(insights.contains { $0.title == "Pattern detected" })
    }

    // MARK: - topCategory

    private func insight(_ type: InsightEngine.InsightType) -> InsightEngine.Insight {
        InsightEngine.Insight(icon: "circle", title: "", description: "", type: type)
    }

    func test_topCategory_warningAfterPositiveStreak_returnsWarning() {
        let insights = [insight(.positive), insight(.neutral), insight(.warning)]
        XCTAssertEqual(InsightEngine.topCategory(of: insights), .warning)
    }

    func test_topCategory_positiveAndNeutral_returnsNeutral() {
        XCTAssertEqual(InsightEngine.topCategory(of: [insight(.positive), insight(.neutral)]), .neutral)
    }

    func test_topCategory_noInsights_returnsNil() {
        XCTAssertNil(InsightEngine.topCategory(of: []))
    }
}
