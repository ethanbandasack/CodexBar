import CodexBarCore
import Foundation
import SwiftUI
import Testing
@testable import CodexBar

struct MenuCardQuotaWarningMarkerTests {
    @Test
    func `progress fill matches rounded edge labels`() {
        #expect(UsageProgressBar.renderedFillPercent(0.4) == 0)
        #expect(UsageProgressBar.renderedFillPercent(0.6) == 0.6)
        #expect(UsageProgressBar.renderedFillPercent(99.4) == 99.4)
        #expect(UsageProgressBar.renderedFillPercent(99.6) == 100)
    }

    @Test
    func `quota warning marker geometry matches pace stripe edges`() {
        let rect = UsageProgressBar.warningMarkerRect(
            x: 50,
            size: CGSize(width: 100, height: 6),
            scale: 2)
        let stripe = UsageProgressBar.warningMarkerStripeRect(
            rect,
            scale: 2)

        #expect(rect.width == 5)
        #expect(rect.height == 6)
        #expect(rect.minY == 0)
        #expect(rect.maxY == 6)
        #expect(abs(rect.midX - 50) <= 0.5)
        #expect(stripe.width == 1)
        #expect(stripe.height == rect.height)
        #expect(abs(stripe.midX - rect.midX) <= 0.001)
        #expect(stripe.minX > rect.minX)
        #expect(stripe.maxX < rect.maxX)
    }

    @Test
    func `quota warning marker geometry stays centered across display scales`() {
        let scales: [CGFloat] = [1, 2, 3]

        for scale in scales {
            let rect = UsageProgressBar.warningMarkerRect(
                x: 33,
                size: CGSize(width: 100, height: 6),
                scale: scale)
            let stripe = UsageProgressBar.warningMarkerStripeRect(
                rect,
                scale: scale)

            #expect(rect.minY == 0)
            #expect(rect.height == 6)
            #expect(rect.width == 5)
            #expect(stripe.width == 1)
            #expect(stripe.height == rect.height)
            #expect(abs(stripe.midX - rect.midX) <= 1 / scale)
            #expect(stripe.minX > rect.minX)
            #expect(stripe.maxX < rect.maxX)
        }
    }

    @Test
    func `workday boundary is a subtle lower tick`() {
        let rect = UsageProgressBar.workdayMarkerRect(
            x: 50,
            size: CGSize(width: 100, height: 6),
            scale: 2)

        #expect(rect.width == 0.5)
        #expect(rect.height == 3)
        #expect(rect.minY == 3)
        #expect(abs(rect.midX - 50) <= 0.5)
    }

    @Test
    func `high contrast workday boundary is full height and ninety six percent wider`() {
        let scales: [CGFloat] = [1, 2, 3]

        for scale in scales {
            let rect = UsageProgressBar.workdayMarkerRect(
                x: 50,
                size: CGSize(width: 100, height: 6),
                scale: scale,
                appearance: .highContrast)

            #expect(rect.width == 1.96)
            #expect(rect.height == 6)
            #expect(rect.minY == 0)
            #expect(abs(rect.midX - 50) <= 1 / scale)
        }
    }

    @Test
    func `hidden workday appearance removes boundary markers`() {
        let markers = UsageProgressBar.resolvedMarkers(
            warningPercents: [80],
            workdayPercents: [20, 40, 60, 80],
            workdayAppearance: .hidden)

        #expect(markers == [.init(percent: 80, kind: .quotaWarning)])
    }

    @Test
    func `quota warning wins when marker kinds overlap`() {
        let markers = UsageProgressBar.resolvedMarkers(
            warningPercents: [50, 80],
            workdayPercents: [20, 50, 60])

        #expect(markers == [
            .init(percent: 20, kind: .workdayBoundary),
            .init(percent: 50, kind: .quotaWarning),
            .init(percent: 60, kind: .workdayBoundary),
            .init(percent: 80, kind: .quotaWarning),
        ])
    }

    @Test
    func `marker resolver removes edges duplicates and invalid values`() {
        let markers = UsageProgressBar.resolvedMarkers(
            warningPercents: [-10, 0, 50, 50, 100, 120],
            workdayPercents: [Double.nan, 25, 25])

        #expect(markers == [
            .init(percent: 25, kind: .workdayBoundary),
            .init(percent: 50, kind: .quotaWarning),
        ])
    }

    @Test
    func `omits quota warning markers for disabled windows`() throws {
        let now = Date()
        let metadata = try #require(ProviderDefaults.metadata[.codex])
        let identity = ProviderIdentitySnapshot(
            providerID: .codex,
            accountEmail: nil,
            accountOrganization: nil,
            loginMethod: "Plus Plan")
        let snapshot = UsageSnapshot(
            primary: RateWindow(
                usedPercent: 20,
                windowMinutes: 300,
                resetsAt: nil,
                resetDescription: nil),
            secondary: RateWindow(
                usedPercent: 40,
                windowMinutes: 10080,
                resetsAt: nil,
                resetDescription: nil),
            updatedAt: now,
            identity: identity)
        let codexProjection = CodexConsumerProjection.make(
            surface: .liveCard,
            context: CodexConsumerProjection.Context(
                snapshot: snapshot,
                rawUsageError: nil,
                liveCredits: nil,
                rawCreditsError: nil,
                liveDashboard: nil,
                rawDashboardError: nil,
                dashboardAttachmentAuthorized: false,
                dashboardRequiresLogin: false,
                now: now))

        let model = UsageMenuCardView.Model.make(.init(
            provider: .codex,
            metadata: metadata,
            snapshot: snapshot,
            codexProjection: codexProjection,
            credits: nil,
            creditsError: nil,
            dashboardError: nil,
            tokenSnapshot: nil,
            tokenError: nil,
            account: AccountInfo(email: nil, plan: nil),
            isRefreshing: false,
            lastError: nil,
            usageBarsShowUsed: false,
            resetTimeDisplayStyle: .countdown,
            tokenCostUsageEnabled: false,
            showOptionalCreditsAndExtraUsage: false,
            hidePersonalInfo: false,
            quotaWarningThresholds: [.session: [50], .weekly: []],
            now: now))

        #expect(model.metrics.count == 2)
        #expect(model.metrics.first?.warningMarkerPercents == [50])
        #expect(model.metrics[1].warningMarkerPercents.isEmpty)
    }

    @Test
    func `work day marker percents for 5-day week`() {
        #expect(workDayMarkerPercents(workDays: 5, windowMinutes: 10080) == [20.0, 40.0, 60.0, 80.0])
    }

    @Test
    func `work day marker percents for 4-day week`() {
        #expect(workDayMarkerPercents(workDays: 4, windowMinutes: 10080) == [25.0, 50.0, 75.0])
    }

    @Test
    func `work day marker percents for 7-day week`() {
        let markers = workDayMarkerPercents(workDays: 7, windowMinutes: 10080)
        #expect(markers.count == 6)
        #expect(abs(markers[0] - 14.2857) < 0.001)
        #expect(abs(markers[5] - 85.7143) < 0.001)
    }

    @Test
    func `work day marker percents nil work days returns empty`() {
        #expect(workDayMarkerPercents(workDays: nil, windowMinutes: 10080).isEmpty)
    }

    @Test
    func `work day marker percents nil window minutes returns empty`() {
        #expect(workDayMarkerPercents(workDays: 5, windowMinutes: nil).isEmpty)
    }

    @Test
    func `work day marker percents non-weekly window returns empty`() {
        #expect(workDayMarkerPercents(workDays: 5, windowMinutes: 300).isEmpty)
        #expect(workDayMarkerPercents(workDays: 5, windowMinutes: 1440).isEmpty)
    }

    @Test
    func `work day marker percents invalid work days returns empty`() {
        #expect(workDayMarkerPercents(workDays: 1, windowMinutes: 10080).isEmpty)
        #expect(workDayMarkerPercents(workDays: 0, windowMinutes: 10080).isEmpty)
        #expect(workDayMarkerPercents(workDays: 8, windowMinutes: 10080).isEmpty)
        #expect(workDayMarkerPercents(workDays: -1, windowMinutes: 10080).isEmpty)
    }

    @Test
    func `pace tick geometry stays centered across display scales`() {
        for scale: CGFloat in [1, 2, 3] {
            let tick = UsageProgressBar.paceTickRect(
                x: 60,
                size: CGSize(width: 100, height: 6),
                scale: scale)
            #expect(tick.width == 1.5)
            #expect(tick.height == 6)
            #expect(tick.minY == 0)
            #expect(abs(tick.midX - 60) <= 1 / scale)
        }
    }

    @Test
    @MainActor
    func `metric row applies semantic severity colors for used and remaining styles`() {
        func tint(percent: Double, style: UsageMenuCardView.Model.PercentStyle, retained: Bool = false) -> Color {
            let metric = UsageMenuCardView.Model.Metric(
                id: "session",
                title: "Session",
                percent: percent,
                percentStyle: style,
                resetText: nil,
                detailText: nil,
                detailLeftText: nil,
                detailRightText: nil,
                pacePercent: nil,
                paceOnTop: true)
            return MetricRow(
                metric: metric,
                layoutMetric: metric,
                title: metric.title,
                isRetainedMeasurement: retained).barTint
        }

        #expect(tint(percent: 45, style: .used) == UsageSeverity.normal.popoverBarColor)
        #expect(tint(percent: 70, style: .used) == UsageSeverity.warning.popoverBarColor)
        #expect(tint(percent: 90, style: .used) == UsageSeverity.critical.popoverBarColor)

        #expect(tint(percent: 55, style: .left) == UsageSeverity.normal.popoverBarColor)
        #expect(tint(percent: 30, style: .left) == UsageSeverity.warning.popoverBarColor)
        #expect(tint(percent: 10, style: .left) == UsageSeverity.critical.popoverBarColor)

        #expect(tint(percent: 95, style: .used, retained: true) == UsageMenuCardView.Model.staleProgressColor)
    }
}
