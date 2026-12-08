import AppKit
import SwiftUI

enum UsageSeverity: Equatable, Hashable, Sendable {
    case normal
    case warning
    case critical

    static let popoverWarningThreshold: Double = 70
    static let menuBarWarningThreshold: Double = 75
    static let criticalThreshold: Double = 90

    static func usedPercent(from percent: Double, isUsed: Bool) -> Double {
        let clamped = min(100, max(0, percent))
        return isUsed ? clamped : max(0, 100 - clamped)
    }

    static func popoverBar(usedPercent: Double) -> Self {
        Self.resolve(usedPercent: usedPercent, warningThreshold: Self.popoverWarningThreshold)
    }

    static func menuBar(usedPercent: Double) -> Self {
        Self.resolve(usedPercent: usedPercent, warningThreshold: Self.menuBarWarningThreshold)
    }

    func menuBarColor(isDarkAppearance: Bool) -> NSColor? {
        switch self {
        case .normal:
            nil
        case .warning:
            isDarkAppearance
                ? NSColor(srgbRed: 0.98, green: 0.75, blue: 0.14, alpha: 1)
                : NSColor(srgbRed: 0.85, green: 0.47, blue: 0.02, alpha: 1)
        case .critical:
            NSColor.systemRed
        }
    }

    var popoverBarColor: Color {
        switch self {
        case .normal:
            Color(nsColor: .systemGreen)
        case .warning:
            Color(nsColor: .systemOrange)
        case .critical:
            Color(nsColor: .systemRed)
        }
    }

    private static func resolve(usedPercent: Double, warningThreshold: Double) -> Self {
        let clamped = min(100, max(0, usedPercent))
        if clamped >= Self.criticalThreshold {
            return .critical
        }
        if clamped >= warningThreshold {
            return .warning
        }
        return .normal
    }
}
