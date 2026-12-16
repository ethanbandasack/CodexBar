import AppKit

extension MenuBarLayoutRenderer {
    /// Composites a single-line leading icon + text title onto one 22pt Retina image so the icon
    /// and digits share the exact optical vertical center and a fixed 3.5pt gap across all states.
    static func singleLineCompositeStatusImage(
        rendered: MenuBarLayoutRenderedTitle,
        appearance: NSAppearance? = nil) -> NSImage?
    {
        guard let icon = rendered.leadingIcon,
              rendered.statusImage == nil,
              rendered.attributedTitle.length > 0,
              !rendered.attributedTitle.string.contains("\n"),
              !rendered.attributedTitle.string.contains("\u{FFFC}")
        else { return nil }

        let rawTitle = rendered.attributedTitle
        let trimmedRange: NSRange = rawTitle.string.hasPrefix("\u{2009}")
            ? NSRange(location: 1, length: rawTitle.length - 1)
            : NSRange(location: 0, length: rawTitle.length)
        guard trimmedRange.length > 0 else { return nil }

        let text = NSMutableAttributedString(attributedString: rawTitle.attributedSubstring(from: trimmedRange))
        let fullRange = NSRange(location: 0, length: text.length)
        text.removeAttribute(.baselineOffset, range: fullRange)
        let font = (text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            ?? NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let immutableText = NSAttributedString(attributedString: text)
        let textBounds = immutableText.boundingRect(
            with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])

        let iconGap: CGFloat = 3.5
        let iconSize = icon.size
        let totalWidth = max(1, ceil(iconSize.width + iconGap + textBounds.width))
        let height: CGFloat = 22
        let shift = CGFloat(rendered.verticalAdjustment)
        let iconRect = NSRect(
            x: 0,
            y: floor((height - iconSize.height) / 2) + shift,
            width: iconSize.width,
            height: iconSize.height)
        let textY = ((height - font.capHeight) / 2 + font.descender).rounded() + shift
        let textPoint = NSPoint(x: iconSize.width + iconGap - textBounds.minX, y: textY)

        // Check whether all runs are monochrome template-compatible.
        let isTemplate = icon.isTemplate && self.isMonochromeTitle(immutableText)
        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: false) { _ in
            let draw = {
                icon.draw(in: iconRect)
                immutableText.draw(at: textPoint)
            }
            if let appearance, !isTemplate {
                appearance.performAsCurrentDrawingAppearance(draw)
            } else {
                draw()
            }
            return true
        }
        image.isTemplate = isTemplate
        return image
    }

    private static func isMonochromeTitle(_ title: NSAttributedString) -> Bool {
        var monochrome = true
        let fullRange = NSRange(location: 0, length: title.length)
        title.enumerateAttributes(in: fullRange) { attrs, _, stop in
            if let color = attrs[.foregroundColor] as? NSColor,
               color != .controlTextColor, color != .labelColor
            {
                monochrome = false
                stop.pointee = true
                return
            }
            if let attachment = attrs[.attachment] as? NSTextAttachment,
               attachment.image?.isTemplate == false
            {
                monochrome = false
                stop.pointee = true
            }
        }
        return monochrome
    }

    /// Automatic amber/red tint at warning (75%) and critical (90%) usage thresholds.
    /// Keeps the menu bar monochrome neutral below 75% and in stale, selected, or accessible states.
    static func effectiveSeverityTintColor(
        lines: [[MenuBarLayoutToken]],
        data: MenuBarLayoutRenderData,
        options: MenuBarLayoutRenderOptions) -> NSColor?
    {
        guard !options.isHighlighted, !options.isStale, !options.highContrast,
              !options.appearanceName.localizedCaseInsensitiveContains("accessibility")
        else { return nil }
        guard let usedPercent = self.severityUsedPercent(lines: lines, data: data) else { return nil }
        let isDark = options.appearanceName.localizedCaseInsensitiveContains("dark")
        return UsageSeverity.menuBar(usedPercent: usedPercent).menuBarColor(isDarkAppearance: isDark)
    }

    private static func severityUsedPercent(
        lines: [[MenuBarLayoutToken]],
        data: MenuBarLayoutRenderData) -> Double?
    {
        var hasIconOrBar = false
        for token in lines.joined() {
            switch token {
            case let .percent(window), let .progressBar(window):
                if let rateWindow = self.window(window, data: data) {
                    return rateWindow.usedPercent
                }
            case let .lanePercent(lane):
                if let rateWindow = self.laneWindow(lane, data: data) {
                    return rateWindow.usedPercent
                }
            case let .extraPercent(id):
                if let rateWindow = data.extraWindow(id)?.window {
                    return rateWindow.usedPercent
                }
            case .icon, .usageBar:
                hasIconOrBar = true
            default:
                continue
            }
        }
        guard hasIconOrBar else { return nil }
        return (data.automatic ?? data.session ?? data.primary ?? data.weekly)?.usedPercent
    }
}
