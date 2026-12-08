import CodexBarCore
import SwiftUI

struct MetricRow: View {
    let metric: UsageMenuCardView.Model.Metric
    let layoutMetric: UsageMenuCardView.Model.Metric
    let title: String
    var isRetainedMeasurement = false
    var compact = false
    @Environment(\.menuItemHighlighted) private var isHighlighted

    private var isRetained: Bool {
        self.metric.retainedMeasurementOverride
            ?? (self.isRetainedMeasurement && !self.metric.isSyntheticCreditLane)
    }

    private var severity: UsageSeverity {
        let usedPercent = UsageSeverity.usedPercent(
            from: self.metric.percent,
            isUsed: self.metric.percentStyle == .used)
        return UsageSeverity.popoverBar(usedPercent: usedPercent)
    }

    /// Semantic green/amber/red fill based on used percentage; stale gray when showing a retained measurement.
    var barTint: Color {
        guard !self.isRetained else {
            return UsageMenuCardView.Model.staleProgressColor
        }
        return self.severity.popoverBarColor
    }

    private var percentTint: Color {
        if self.isHighlighted {
            return MenuHighlightStyle.selectionText
        }
        if self.isRetained {
            return MenuHighlightStyle.normalSecondaryText
        }
        switch self.severity {
        case .normal:
            return MenuHighlightStyle.normalPrimaryText
        case .warning, .critical:
            return self.severity.popoverBarColor
        }
    }

    private var compactPercentText: String {
        UsageFormatter.percentString(self.metric.percent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let statusText = self.metric.statusText {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(self.title)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(statusText)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                        .lineLimit(1)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(self.title)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(self.compactPercentText)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(self.percentTint)
                        .lineLimit(1)
                }
                UsageProgressBar(
                    percent: self.metric.percent,
                    tint: self.barTint,
                    accessibilityLabel: self.metric.percentStyle.accessibilityLabel,
                    pacePercent: self.metric.pacePercent,
                    paceOnTop: self.metric.paceOnTop,
                    warningMarkerPercents: self.metric.warningMarkerPercents,
                    workdayMarkerPercents: self.metric.workdayMarkerPercents,
                    workdayTickAppearance: self.metric.workdayTickAppearance)
                if !self.compact {
                    self.footerRow
                }
            }
        }
        .help(self.metric.helpText ?? "")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(self.metric.cardStyle ? 10 : 0)
        .background(self.metric.cardStyle ? Color.secondary.opacity(self.isHighlighted ? 0.2 : 0.08) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: self.metric.cardStyle ? 10 : 0))
    }

    @ViewBuilder
    private var footerRow: some View {
        let reset = self.trimmed(self.metric.resetText)
        let pace = self.trimmed(self.metric.detailLeftText)
        let detail = self.trimmed(self.metric.detailText)
        if reset != nil || pace != nil {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let reset {
                    Text(reset)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 6)
                if let pace {
                    Text(pace)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        } else if let detail {
            Text(detail)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func trimmed(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }
}
