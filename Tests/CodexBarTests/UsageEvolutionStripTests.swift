import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

struct UsageEvolutionStripTests {
    private static let baseDate = Date(timeIntervalSince1970: 1_793_000_000)

    @Test
    func `returns nil when fewer than two distinct points exist`() {
        #expect(UsageEvolutionModel.make(provider: .codex, histories: [], snapshot: nil) == nil)

        let single = PlanUtilizationSeriesHistory(
            name: .session,
            windowMinutes: 300,
            entries: [
                PlanUtilizationHistoryEntry(
                    capturedAt: Self.baseDate,
                    usedPercent: 40,
                    resetsAt: Self.baseDate.addingTimeInterval(3600)),
            ])
        #expect(UsageEvolutionModel.make(provider: .codex, histories: [single], snapshot: nil) == nil)
    }

    @Test
    func `prefers session series and collapses repeated polls within one reset window`() throws {
        let resetA = Self.baseDate.addingTimeInterval(3600)
        let resetB = Self.baseDate.addingTimeInterval(3600 * 6)
        let session = PlanUtilizationSeriesHistory(
            name: .session,
            windowMinutes: 300,
            entries: [
                PlanUtilizationHistoryEntry(capturedAt: Self.baseDate, usedPercent: 25, resetsAt: resetA),
                PlanUtilizationHistoryEntry(
                    capturedAt: Self.baseDate.addingTimeInterval(600),
                    usedPercent: 60,
                    resetsAt: resetA),
                PlanUtilizationHistoryEntry(
                    capturedAt: Self.baseDate.addingTimeInterval(3600 * 5),
                    usedPercent: 90,
                    resetsAt: resetB),
            ])
        let weekly = PlanUtilizationSeriesHistory(
            name: .weekly,
            windowMinutes: 10080,
            entries: [
                PlanUtilizationHistoryEntry(capturedAt: Self.baseDate, usedPercent: 10, resetsAt: resetA),
                PlanUtilizationHistoryEntry(
                    capturedAt: Self.baseDate.addingTimeInterval(86400),
                    usedPercent: 20,
                    resetsAt: resetB),
            ])

        let model = try #require(UsageEvolutionModel.make(
            provider: .claude,
            histories: [weekly, session],
            snapshot: nil))
        #expect(model.points.count == 2)
        #expect(model.points.map(\.usedPercent) == [60, 90])
        #expect(model.averagePercent == 75)
        #expect(model.peakPercent == 90)
        #expect(model.statsSummary == "Average 75% · Peak 90%")
        #expect(model.title == "Session · Recent windows")
    }

    @Test
    func `renders natural French labels for evolution strip and timestamps`() throws {
        let resetA = Self.baseDate.addingTimeInterval(3600)
        let resetB = Self.baseDate.addingTimeInterval(3600 * 6)
        let session = PlanUtilizationSeriesHistory(
            name: .session,
            windowMinutes: 300,
            entries: [
                PlanUtilizationHistoryEntry(capturedAt: Self.baseDate, usedPercent: 40, resetsAt: resetA),
                PlanUtilizationHistoryEntry(
                    capturedAt: Self.baseDate.addingTimeInterval(3600 * 5),
                    usedPercent: 80,
                    resetsAt: resetB),
            ])

        try CodexBarLocalizationOverride.$appLanguage.withValue("fr") {
            let model = try #require(UsageEvolutionModel.make(
                provider: .claude,
                histories: [session],
                snapshot: nil))
            #expect(model.title == "Session · Fenêtres récentes")
            #expect(model.statsSummary == "Moyenne 60% · Pic 80%")
            #expect(model.points.last?.summary.hasSuffix("80% utilisé") == true)
            #expect(L("Session") == "Session")
            #expect(L("Updated just now") == "Mis à jour à l’instant")
            #expect(L("Updated relative %@", "il y a 2 min") == "Mis à jour il y a 2 min")
            #expect(L("Resets in %@", "2h 15min") == "Réinitialisation dans 2h 15min")
            #expect(L("On pace") == "Dans les temps")
            #expect(L("Copy error") == "Copier l’erreur")
        }
    }

    @Test
    func `falls back to weekly series and caps to latest fourteen bars`() throws {
        let entries = (0..<20).map { index in
            PlanUtilizationHistoryEntry(
                capturedAt: Self.baseDate.addingTimeInterval(Double(index) * 86400),
                usedPercent: Double(index * 5),
                resetsAt: Self.baseDate.addingTimeInterval(Double(index + 1) * 86400))
        }
        let weekly = PlanUtilizationSeriesHistory(
            name: .weekly,
            windowMinutes: 10080,
            entries: entries)

        let model = try #require(UsageEvolutionModel.make(
            provider: .codex,
            histories: [weekly],
            snapshot: nil))
        #expect(model.points.count == UsageEvolutionModel.maxBars)
        #expect(model.points.first?.usedPercent == 30)
        #expect(model.points.last?.usedPercent == 95)
        #expect(model.peakPercent == 95)
    }

    @Test
    func `menu card model populates usageEvolution only when history is supplied`() throws {
        let metadata = try #require(ProviderDefaults.metadata[.codex])
        let emptyModel = UsageMenuCardView.Model.make(.init(
            provider: .codex,
            metadata: metadata,
            snapshot: nil,
            credits: nil,
            creditsError: nil,
            dashboardError: nil,
            tokenSnapshot: nil,
            tokenError: nil,
            account: AccountInfo(email: nil, plan: nil),
            isRefreshing: false,
            lastError: nil,
            usageBarsShowUsed: true,
            resetTimeDisplayStyle: .countdown,
            tokenCostUsageEnabled: false,
            showOptionalCreditsAndExtraUsage: false,
            hidePersonalInfo: false,
            now: Self.baseDate))
        #expect(emptyModel.usageEvolution == nil)

        let history = PlanUtilizationSeriesHistory(
            name: .session,
            windowMinutes: 300,
            entries: [
                PlanUtilizationHistoryEntry(
                    capturedAt: Self.baseDate,
                    usedPercent: 40,
                    resetsAt: Self.baseDate.addingTimeInterval(3600)),
                PlanUtilizationHistoryEntry(
                    capturedAt: Self.baseDate.addingTimeInterval(18000),
                    usedPercent: 80,
                    resetsAt: Self.baseDate.addingTimeInterval(21600)),
            ])
        let populatedModel = UsageMenuCardView.Model.make(.init(
            provider: .codex,
            metadata: metadata,
            snapshot: nil,
            credits: nil,
            creditsError: nil,
            dashboardError: nil,
            tokenSnapshot: nil,
            tokenError: nil,
            account: AccountInfo(email: nil, plan: nil),
            isRefreshing: false,
            lastError: nil,
            usageBarsShowUsed: true,
            resetTimeDisplayStyle: .countdown,
            tokenCostUsageEnabled: false,
            showOptionalCreditsAndExtraUsage: false,
            hidePersonalInfo: false,
            now: Self.baseDate,
            planUtilizationHistories: [history]))
        let evolution = try #require(populatedModel.usageEvolution)
        #expect(evolution.averagePercent == 60)
        #expect(evolution.peakPercent == 80)
    }
}
