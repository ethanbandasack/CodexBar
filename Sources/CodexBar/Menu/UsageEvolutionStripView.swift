import CodexBarCore
import Foundation
import SwiftUI

struct UsageEvolutionModel: Equatable, Sendable {
    struct Point: Equatable, Identifiable, Sendable {
        let id: String
        let usedPercent: Double
        let capturedAt: Date
        let summary: String
    }

    static let maxBars = 14
    private static let minimumBars = 2

    let title: String
    let averagePercent: Int
    let peakPercent: Int
    let points: [Point]

    var statsSummary: String {
        let averagePart = L("%@ %@", L("metric_pref_average"), "\(self.averagePercent)%")
        let peakPart = L("Peak %@", "\(self.peakPercent)%")
        return L("%@ · %@", averagePart, peakPart)
    }

    static func make(
        provider: UsageProvider,
        histories: [PlanUtilizationSeriesHistory],
        snapshot: UsageSnapshot?) -> Self?
    {
        let visible = PlanUtilizationHistoryChartMenuView.visibleSeries(
            histories: histories,
            provider: provider,
            snapshot: snapshot)
        guard let chosen = Self.preferredSeries(from: visible) else { return nil }
        let collapsed = Self.collapsedPoints(from: chosen.history.entries)
        guard collapsed.count >= Self.minimumBars else { return nil }

        let recent = Array(collapsed.suffix(Self.maxBars))
        let values = recent.map(\.usedPercent)
        let avg = Int((values.reduce(0, +) / Double(values.count)).rounded())
        let peak = Int((values.max() ?? 0).rounded())
        return Self(
            title: L("%@ · %@", chosen.title, L("Recent windows")),
            averagePercent: avg,
            peakPercent: peak,
            points: recent)
    }

    private static func preferredSeries(
        from series: [PlanUtilizationHistoryChartMenuView.VisibleSeries])
        -> PlanUtilizationHistoryChartMenuView.VisibleSeries?
    {
        let withEnoughEntries = series.filter {
            Self.collapsedPoints(from: $0.history.entries).count >= Self.minimumBars
        }
        return withEnoughEntries.first(where: { $0.selection.name == .session })
            ?? withEnoughEntries.first(where: { $0.selection.name == .weekly })
            ?? withEnoughEntries.first
    }

    private static func collapsedPoints(from entries: [PlanUtilizationHistoryEntry]) -> [Point] {
        guard !entries.isEmpty else { return [] }
        let sorted = entries.sorted(by: PlanUtilizationHistoryEntry.precedes)
        var buckets: [(key: String, entry: PlanUtilizationHistoryEntry)] = []
        var indexByKey: [String: Int] = [:]

        for entry in sorted {
            let clampedUsed = min(100, max(0, entry.usedPercent))
            let normalized = PlanUtilizationHistoryEntry(
                capturedAt: entry.capturedAt,
                usedPercent: clampedUsed,
                resetsAt: entry.resetsAt)
            // Collapse repeated polls inside the same reset cycle to the cycle's peak usage.
            let key = if let resetsAt = entry.resetsAt {
                "reset:\(Int((resetsAt.timeIntervalSince1970 / 120).rounded()))"
            } else {
                "sample:\(Int(entry.capturedAt.timeIntervalSince1970))"
            }
            if let existingIndex = indexByKey[key] {
                if normalized.usedPercent >= buckets[existingIndex].entry.usedPercent {
                    buckets[existingIndex].entry = normalized
                }
            } else {
                indexByKey[key] = buckets.count
                buckets.append((key: key, entry: normalized))
            }
        }

        let formatter = Self.makeDateFormatter()
        return buckets.map { bucket in
            let percent = Int(bucket.entry.usedPercent.rounded())
            let timestamp = formatter.string(from: bucket.entry.capturedAt)
            return Point(
                id: bucket.key,
                usedPercent: bucket.entry.usedPercent,
                capturedAt: bucket.entry.capturedAt,
                summary: L("%@ · %@", timestamp, L("%@ used", "\(percent)%")))
        }
    }

    private static func makeDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = codexBarLocalizedResourceLocale()
        formatter.setLocalizedDateFormatFromTemplate("MMMdHm")
        return formatter
    }
}

struct UsageEvolutionStripView: View {
    let model: UsageEvolutionModel
    @Environment(\.menuItemHighlighted) private var isHighlighted
    @State private var selectedPointID: String?

    var body: some View {
        let hoveredSummary = self.selectedPointID.flatMap { id in
            self.model.points.first(where: { $0.id == id })?.summary
        }
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(self.model.title)
                    .font(.caption2)
                    .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(hoveredSummary ?? self.model.statsSummary)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            MenuUsageBarStrip(
                points: self.barPoints,
                baseColor: UsageSeverity.normal.popoverBarColor,
                selection: self.$selectedPointID)
                .frame(height: 28)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(self.model.title), \(self.model.statsSummary)")
    }

    private var barPoints: [MenuUsageBarPoint] {
        self.model.points.map { point in
            MenuUsageBarPoint(
                id: point.id,
                value: point.usedPercent,
                hoverSummary: point.summary,
                accessibilityValue: point.summary,
                tint: UsageSeverity.popoverBar(usedPercent: point.usedPercent).popoverBarColor)
        }
    }
}

/// Minimal inline spend summary replacing the multi-section cost dashboard inside the main card.
struct CompactSpendStripView: View {
    let model: InlineUsageDashboardModel
    let showsChart: Bool
    @Environment(\.menuItemHighlighted) private var isHighlighted
    @State private var selectedPointID: String?

    var body: some View {
        let hoveredSummary = self.selectedPointID.flatMap { id in
            self.model.points.first(where: { $0.id == id })?.hoverDetail?.summary
        }
        VStack(alignment: .leading, spacing: 4) {
            if !self.model.kpis.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(hoveredSummary ?? self.kpiSummary)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                }
            }
            if self.showsChart, !self.model.points.isEmpty {
                MenuUsageBarStrip(
                    points: self.model.points.map(\.menuUsageBarPoint),
                    baseColor: self.model.chartColor,
                    selection: self.$selectedPointID)
                    .frame(height: 28)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(self.model.accessibilityLabel)
    }

    private var kpiSummary: String {
        self.model.kpis.prefix(2).map { "\($0.title) \($0.value)" }.joined(separator: " · ")
    }
}
