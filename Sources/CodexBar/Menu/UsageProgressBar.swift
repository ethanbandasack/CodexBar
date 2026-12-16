import SwiftUI

/// Static progress fill with no implicit animations, used inside the menu card.
struct UsageProgressBar: View {
    enum MarkerKind: Equatable {
        case quotaWarning
        case workdayBoundary
    }

    struct Marker: Equatable {
        let percent: Double
        let kind: MarkerKind
    }

    private nonisolated static let paceTickWidth: CGFloat = 1.5
    private nonisolated static let warningMarkerPunchWidth: CGFloat = 5
    private nonisolated static let warningMarkerStripeWidth: CGFloat = 1

    let percent: Double
    let tint: Color
    let accessibilityLabel: String
    let pacePercent: Double?
    let paceOnTop: Bool
    let warningMarkerPercents: [Double]
    let workdayMarkerPercents: [Double]
    let workdayTickAppearance: WorkdayTickAppearance
    @Environment(\.menuItemHighlighted) private var isHighlighted
    @Environment(\.displayScale) private var displayScale

    init(
        percent: Double,
        tint: Color,
        accessibilityLabel: String,
        pacePercent: Double? = nil,
        paceOnTop: Bool = true,
        warningMarkerPercents: [Double] = [],
        workdayMarkerPercents: [Double] = [],
        workdayTickAppearance: WorkdayTickAppearance = .subtle)
    {
        self.percent = percent
        self.tint = tint
        self.accessibilityLabel = accessibilityLabel
        self.pacePercent = pacePercent
        self.paceOnTop = paceOnTop
        self.warningMarkerPercents = warningMarkerPercents
        self.workdayMarkerPercents = workdayMarkerPercents
        self.workdayTickAppearance = workdayTickAppearance
    }

    private var clamped: Double {
        min(100, max(0, self.percent))
    }

    var body: some View {
        // Draw track, fill, and ticks in a single Canvas to avoid SwiftUI compositing modifiers
        // (.compositingGroup, .blendMode) that trigger RenderBox shader bugs on macOS 26.x (#805).
        Canvas { context, size in
            let scale = max(self.displayScale, 1)
            let fillPercent = Self.renderedFillPercent(self.clamped)
            let fillWidth = size.width * fillPercent / 100
            let markers = Self.resolvedMarkers(
                warningPercents: self.warningMarkerPercents,
                workdayPercents: self.workdayMarkerPercents,
                workdayAppearance: self.workdayTickAppearance)

            let rect = CGRect(origin: .zero, size: size)
            let capsulePath = Path(roundedRect: rect, cornerRadius: size.height / 2)
            context.clip(to: capsulePath)

            // Track
            context.fill(capsulePath, with: .color(MenuHighlightStyle.progressTrack(self.isHighlighted)))

            // Fill
            if fillWidth > 0 {
                let fillRect = CGRect(x: 0, y: 0, width: min(fillWidth, size.width), height: size.height)
                let fillPath = Path(roundedRect: fillRect, cornerRadius: size.height / 2)
                context.fill(
                    fillPath,
                    with: .color(MenuHighlightStyle.progressTint(self.isHighlighted, fallback: self.tint)))
            }

            // Subtle markers clipped inside the capsule without punching holes through the fill.
            for marker in markers {
                let x = size.width * marker.percent / 100
                switch marker.kind {
                case .quotaWarning:
                    let markerRect = Self.warningMarkerRect(x: x, size: size, scale: scale)
                    let stripeRect = Self.warningMarkerStripeRect(markerRect, scale: scale)
                    context.fill(
                        Path(stripeRect),
                        with: .color(Self.warningMarkerColor(isHighlighted: self.isHighlighted)))
                case .workdayBoundary:
                    let markerRect = Self.workdayMarkerRect(
                        x: x,
                        size: size,
                        scale: scale,
                        appearance: self.workdayTickAppearance)
                    context.fill(
                        Path(markerRect),
                        with: .color(Self.workdayMarkerColor(
                            isHighlighted: self.isHighlighted,
                            appearance: self.workdayTickAppearance)))
                }
            }

            // Neutral vertical pace tick clipped to the capsule.
            if let pacePercent = self.pacePercent {
                let paceX = size.width * Self.clampedPercent(pacePercent) / 100
                let tickRect = Self.paceTickRect(x: paceX, size: size, scale: scale)
                context.fill(
                    Path(tickRect),
                    with: .color(Self.paceTickColor(isHighlighted: self.isHighlighted)))
            }
        }
        .frame(height: 7)
        .accessibilityLabel(self.accessibilityLabel)
        .accessibilityValue(self.markerAccessibilityValue)
    }

    private var markerAccessibilityValue: String {
        var parts = [L("%d percent", Self.displayPercent(self.clamped))]
        let markers = Self.resolvedMarkers(
            warningPercents: self.warningMarkerPercents,
            workdayPercents: self.workdayMarkerPercents,
            workdayAppearance: self.workdayTickAppearance)
        let warnings = markers.filter { $0.kind == .quotaWarning }.map(Self.markerPercentText)
        let workdays = markers.filter { $0.kind == .workdayBoundary }.map(Self.markerPercentText)
        if !warnings.isEmpty {
            parts.append("\(L("quota_warnings_title")): \(warnings.joined(separator: ", "))")
        }
        if !workdays.isEmpty {
            parts.append("\(L("weekly_progress_work_days_title")): \(workdays.joined(separator: ", "))")
        }
        return parts.joined(separator: ". ")
    }

    nonisolated static func resolvedMarkers(
        warningPercents: [Double],
        workdayPercents: [Double],
        workdayAppearance: WorkdayTickAppearance = .subtle) -> [Marker]
    {
        let warnings = Self.normalizedMarkerPercents(warningPercents)
        let workdays = workdayAppearance == .hidden ? [] : Self.normalizedMarkerPercents(workdayPercents)
            .filter { workday in !warnings.contains { abs($0 - workday) < 0.001 } }
        return (
            warnings.map { Marker(percent: $0, kind: .quotaWarning) } +
                workdays.map { Marker(percent: $0, kind: .workdayBoundary) })
            .sorted { lhs, rhs in lhs.percent < rhs.percent }
    }

    private nonisolated static func normalizedMarkerPercents(_ values: [Double]) -> [Double] {
        values
            .map(self.clampedPercent)
            .filter { $0 > 0 && $0 < 100 }
            .reduce(into: [Double]()) { result, value in
                if !result.contains(where: { abs($0 - value) < 0.001 }) {
                    result.append(value)
                }
            }
    }

    private nonisolated static func markerPercentText(_ marker: Marker) -> String {
        "\(Int(marker.percent.rounded()))%"
    }

    /// Aligns edge rendering with the rounded percent label: sub-0.5% is empty and 99.5%+ is full.
    nonisolated static func renderedFillPercent(_ percent: Double) -> Double {
        let clamped = Self.clampedPercent(percent)
        let displayPercent = Self.displayPercent(clamped)
        if displayPercent <= 0 { return 0 }
        if displayPercent >= 100 { return 100 }
        return clamped
    }

    nonisolated static func paceTickRect(x: CGFloat, size: CGSize, scale rawScale: CGFloat) -> CGRect {
        let scale = max(rawScale, 1)
        let align: (CGFloat) -> CGFloat = { value in
            (value * scale).rounded() / scale
        }
        let width = Self.paceTickWidth
        return CGRect(
            x: align(x - width / 2),
            y: 0,
            width: width,
            height: align(size.height))
    }

    nonisolated static func paceTickColor(isHighlighted: Bool) -> Color {
        isHighlighted ? .white.opacity(0.92) : .primary.opacity(0.72)
    }

    nonisolated static func warningMarkerRect(x: CGFloat, size: CGSize, scale rawScale: CGFloat) -> CGRect {
        let scale = max(rawScale, 1)
        let width = Self.warningMarkerPunchWidth
        let align: (CGFloat) -> CGFloat = { value in
            (value * scale).rounded() / scale
        }

        return CGRect(
            x: align(x - width / 2),
            y: 0,
            width: width,
            height: align(size.height))
    }

    nonisolated static func warningMarkerStripeRect(_ markerRect: CGRect, scale rawScale: CGFloat) -> CGRect {
        let scale = max(rawScale, 1)
        let width = min(markerRect.width, max(1 / scale, Self.warningMarkerStripeWidth))
        let align: (CGFloat) -> CGFloat = { value in
            (value * scale).rounded() / scale
        }

        return CGRect(
            x: align(markerRect.midX - width / 2),
            y: markerRect.minY,
            width: width,
            height: markerRect.height)
    }

    nonisolated static func workdayMarkerRect(
        x: CGFloat,
        size: CGSize,
        scale rawScale: CGFloat,
        appearance: WorkdayTickAppearance = .subtle) -> CGRect
    {
        let scale = max(rawScale, 1)
        let width: CGFloat
        let height: CGFloat
        switch appearance {
        case .hidden:
            return .zero
        case .subtle:
            width = 1 / scale
            height = max(1 / scale, size.height * 0.5)
        case .highContrast:
            width = max(1 / scale, 1.96)
            height = size.height
        }
        let align: (CGFloat) -> CGFloat = { value in
            (value * scale).rounded() / scale
        }
        return CGRect(
            x: align(x - width / 2),
            y: align(size.height - height),
            width: width,
            height: align(height))
    }

    nonisolated static func warningMarkerColor(isHighlighted: Bool) -> Color {
        isHighlighted ? .white.opacity(0.9) : .primary.opacity(0.45)
    }

    nonisolated static func workdayMarkerColor(
        isHighlighted: Bool,
        appearance: WorkdayTickAppearance = .subtle) -> Color
    {
        switch appearance {
        case .hidden:
            return .clear
        case .subtle:
            if isHighlighted {
                return .white.opacity(0.55)
            }
            return .primary.opacity(0.28)
        case .highContrast:
            if isHighlighted {
                return .white.opacity(0.96)
            }
            return .primary.opacity(0.85)
        }
    }

    private nonisolated static func displayPercent(_ percent: Double) -> Int {
        Int(self.clampedPercent(percent).rounded())
    }

    private nonisolated static func clampedPercent(_ value: Double?) -> Double {
        guard let value else { return 0 }
        return min(100, max(0, value))
    }
}
