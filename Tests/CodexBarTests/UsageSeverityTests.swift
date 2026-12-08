import AppKit
import CodexBarCore
import Testing
@testable import CodexBar

@MainActor
struct UsageSeverityTests {
    @Test
    func `popover bar severity uses 70 percent warning and 90 percent critical thresholds`() {
        #expect(UsageSeverity.popoverBar(usedPercent: 0) == .normal)
        #expect(UsageSeverity.popoverBar(usedPercent: 69.9) == .normal)
        #expect(UsageSeverity.popoverBar(usedPercent: 70) == .warning)
        #expect(UsageSeverity.popoverBar(usedPercent: 89.9) == .warning)
        #expect(UsageSeverity.popoverBar(usedPercent: 90) == .critical)
        #expect(UsageSeverity.popoverBar(usedPercent: 100) == .critical)
    }

    @Test
    func `menu bar severity stays neutral below 75 percent and switches at 75 and 90`() {
        #expect(UsageSeverity.menuBar(usedPercent: 0) == .normal)
        #expect(UsageSeverity.menuBar(usedPercent: 70) == .normal)
        #expect(UsageSeverity.menuBar(usedPercent: 74.9) == .normal)
        #expect(UsageSeverity.menuBar(usedPercent: 75) == .warning)
        #expect(UsageSeverity.menuBar(usedPercent: 89.9) == .warning)
        #expect(UsageSeverity.menuBar(usedPercent: 90) == .critical)
        #expect(UsageSeverity.menuBar(usedPercent: 100) == .critical)

        #expect(UsageSeverity.normal.menuBarColor(isDarkAppearance: false) == nil)
        #expect(UsageSeverity.normal.menuBarColor(isDarkAppearance: true) == nil)
        #expect(UsageSeverity.warning.menuBarColor(isDarkAppearance: false) != nil)
        #expect(UsageSeverity.warning.menuBarColor(isDarkAppearance: true) != nil)
        #expect(UsageSeverity.critical.menuBarColor(isDarkAppearance: false) == NSColor.systemRed)
        #expect(UsageSeverity.critical.menuBarColor(isDarkAppearance: true) == NSColor.systemRed)
    }

    @Test
    func `usedPercent converts remaining percentages accurately`() {
        #expect(UsageSeverity.usedPercent(from: 80, isUsed: true) == 80)
        #expect(UsageSeverity.usedPercent(from: 20, isUsed: false) == 80)
        #expect(UsageSeverity.usedPercent(from: 10, isUsed: false) == 90)
        #expect(UsageSeverity.usedPercent(from: -5, isUsed: true) == 0)
        #expect(UsageSeverity.usedPercent(from: 120, isUsed: true) == 100)
    }

    @Test
    func `menu bar renderer stays monochrome below 75 percent and tints amber and red above thresholds`() throws {
        let fixture = MenuBarLayoutRendererTests()
        let renderer = MenuBarLayoutRenderer()
        let icon = NSImage(size: NSSize(width: 16, height: 16))
        icon.isTemplate = true

        let belowThreshold = renderer.render(
            layout: .defaultLayout,
            data: fixture.data(automaticUsedPercent: 74),
            icon: icon,
            options: fixture.options(showWindowLabels: false))
        #expect(belowThreshold.leadingIcon?.isTemplate == true)
        let belowColor = belowThreshold.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil)
            as? NSColor
        #expect(belowColor == NSColor.controlTextColor)

        let warning = renderer.render(
            layout: .defaultLayout,
            data: fixture.data(automaticUsedPercent: 75),
            icon: icon,
            options: fixture.options(showWindowLabels: false))
        let warningColor = warning.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(warningColor == UsageSeverity.warning.menuBarColor(isDarkAppearance: false))

        let critical = renderer.render(
            layout: .defaultLayout,
            data: fixture.data(automaticUsedPercent: 90),
            icon: icon,
            options: fixture.options(showWindowLabels: false))
        let criticalColor = critical.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil)
            as? NSColor
        #expect(criticalColor == NSColor.systemRed)
    }

    @Test
    func `menu bar severity tint defers to monochrome when stale highlighted or high contrast`() {
        let fixture = MenuBarLayoutRendererTests()
        let renderer = MenuBarLayoutRenderer()
        let icon = NSImage(size: NSSize(width: 16, height: 16))
        icon.isTemplate = true

        for options in [
            fixture.options(isStale: true, showWindowLabels: false),
            fixture.options(highContrast: true, showWindowLabels: false),
            fixture.options(isHighlighted: true, showWindowLabels: false),
        ] {
            let output = renderer.render(
                layout: .defaultLayout,
                data: fixture.data(automaticUsedPercent: 95),
                icon: icon,
                options: options)
            let color = output.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
            #expect(color != NSColor.systemRed)
        }
    }

    @Test
    func `single line composite status image keeps identical geometry across severity states`() throws {
        let fixture = MenuBarLayoutRendererTests()
        let renderer = MenuBarLayoutRenderer()
        let icon = NSImage(size: NSSize(width: 16, height: 16))
        icon.isTemplate = true
        let opts = fixture.options(monospacedDigits: true, showWindowLabels: false)

        let normal = renderer.render(
            layout: .defaultLayout, data: fixture.data(automaticUsedPercent: 45), icon: icon, options: opts)
        let warning = renderer.render(
            layout: .defaultLayout, data: fixture.data(automaticUsedPercent: 78), icon: icon, options: opts)
        let critical = renderer.render(
            layout: .defaultLayout, data: fixture.data(automaticUsedPercent: 94), icon: icon, options: opts)

        let normalImage = try #require(MenuBarLayoutRenderer.singleLineCompositeStatusImage(rendered: normal))
        let warningImage = try #require(MenuBarLayoutRenderer.singleLineCompositeStatusImage(rendered: warning))
        let criticalImage = try #require(MenuBarLayoutRenderer.singleLineCompositeStatusImage(rendered: critical))

        #expect(normalImage.isTemplate == true)
        #expect(warningImage.isTemplate == false)
        #expect(criticalImage.isTemplate == false)
        #expect(normalImage.size.height == 22)
        #expect(warningImage.size == normalImage.size)
        #expect(criticalImage.size == normalImage.size)
    }
}
