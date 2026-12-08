import AppKit
import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct MenuBarHoverWeeklyTests {
    @Test
    func `weekly hover preview projects session and automatic tokens to weekly`() {
        let sessionLayout = MenuBarLayout(lines: [[.icon, .percent(window: .session)]])
        #expect(sessionLayout.weeklyHoverPreview() == MenuBarLayout(lines: [[.icon, .percent(window: .weekly)]]))

        let autoLayout = MenuBarLayout(lines: [[
            .icon,
            .percent(window: .automatic),
            .resetCountdown,
            .pace(window: .session),
            .progressBar(window: .automatic),
        ]])
        #expect(autoLayout.weeklyHoverPreview() == MenuBarLayout(lines: [[
            .icon,
            .percent(window: .weekly),
            .windowResetCountdown(window: .weekly),
            .pace(window: .weekly),
            .progressBar(window: .weekly),
        ]]))

        // Spend percentage and non-quota tokens stay intact.
        let spendLayout = MenuBarLayout(lines: [[.icon, .percent(window: .spend), .balance]])
        #expect(spendLayout.weeklyHoverPreview() == spendLayout)
    }

    @Test
    func `hovering any icon activates weekly preview and leaving reverts after grace period`() async {
        let firstID = ObjectIdentifier(NSObject())
        let secondID = ObjectIdentifier(NSObject())
        var events: [Bool] = []
        var pointer = NSPoint(x: 110, y: 890)
        let frames = [
            NSRect(x: 100, y: 878, width: 48, height: 22),
            NSRect(x: 152, y: 878, width: 48, height: 22),
        ]

        let coordinator = MenuBarWeeklyHoverCoordinator(
            isEnabled: { true },
            visibleButtonScreenFrames: { frames },
            currentMouseLocation: { pointer },
            sleep: { _ in },
            installEventMonitors: false,
            onActiveChanged: { events.append($0) })

        coordinator.handleMouseEntered(buttonID: firstID)
        #expect(coordinator.isWeeklyPreviewActive == true)
        #expect(events == [true])

        // Moving across to a sibling icon keeps weekly preview active without flicker.
        coordinator.handleMouseExited(buttonID: firstID)
        coordinator.handleMouseEntered(buttonID: secondID)
        await coordinator.waitForExitGraceTaskForTesting()
        #expect(coordinator.isWeeklyPreviewActive == true)
        #expect(events == [true])

        // Moving away from all icons reverts to the normal 5h/session display.
        pointer = NSPoint(x: 400, y: 890)
        coordinator.handleMouseExited(buttonID: secondID)
        await coordinator.waitForExitGraceTaskForTesting()
        #expect(coordinator.isWeeklyPreviewActive == false)
        #expect(events == [true, false])
    }

    @Test
    func `moving vertically below the menu bar reverts immediately`() {
        let buttonID = ObjectIdentifier(NSObject())
        var events: [Bool] = []
        let frames = [NSRect(x: 100, y: 878, width: 48, height: 22)]

        let coordinator = MenuBarWeeklyHoverCoordinator(
            isEnabled: { true },
            visibleButtonScreenFrames: { frames },
            currentMouseLocation: { NSPoint(x: 120, y: 800) },
            sleep: { _ in try await Task.sleep(for: .seconds(10)) },
            installEventMonitors: false,
            onActiveChanged: { events.append($0) })

        coordinator.handleMouseEntered(buttonID: buttonID)
        #expect(coordinator.isWeeklyPreviewActive == true)

        coordinator.handleMouseMoved(to: NSPoint(x: 120, y: 800))
        #expect(coordinator.isWeeklyPreviewActive == false)
        #expect(events == [true, false])
    }

    @Test
    func `clearing hover when menu opens disables weekly preview and ignores enter while disabled`() {
        let buttonID = ObjectIdentifier(NSObject())
        var menuOpen = false
        var events: [Bool] = []

        let coordinator = MenuBarWeeklyHoverCoordinator(
            isEnabled: { !menuOpen },
            visibleButtonScreenFrames: { [] },
            installEventMonitors: false,
            onActiveChanged: { events.append($0) })

        coordinator.handleMouseEntered(buttonID: buttonID)
        #expect(coordinator.isWeeklyPreviewActive == true)

        menuOpen = true
        coordinator.clear(notify: true)
        #expect(coordinator.isWeeklyPreviewActive == false)
        #expect(events == [true, false])

        coordinator.handleMouseEntered(buttonID: buttonID)
        #expect(coordinator.isWeeklyPreviewActive == false)
        #expect(events == [true, false])
    }

    @Test
    func `renderer shows weekly percent while hovering and falls back to normal when weekly is absent`() {
        let renderer = MenuBarLayoutRenderer()
        let baseLayout = MenuBarLayout(lines: [[.icon, .percent(window: .session)]])
        let options = MenuBarLayoutRenderOptions(
            size: .regular,
            highContrast: false,
            showUsed: true,
            conditionals: [],
            appearanceName: NSAppearance.Name.darkAqua.rawValue,
            isDebugApp: false,
            now: Date(timeIntervalSince1970: 1_793_000_000),
            monospacedDigits: true,
            showWindowLabels: false)
        let dataWithWeekly = MenuBarLayoutRenderData(
            provider: UsageProvider.claude.instanceID,
            iconKey: "claude:normal",
            providerName: "Claude",
            accountLabel: nil,
            laneLabels: MenuBarLayoutLaneLabels(provider: .claude, snapshot: nil),
            primary: MenuBarLayoutRenderWindow(RateWindow(
                usedPercent: 12,
                windowMinutes: 300,
                resetsAt: nil,
                resetDescription: nil)),
            secondary: MenuBarLayoutRenderWindow(RateWindow(
                usedPercent: 64,
                windowMinutes: 10080,
                resetsAt: nil,
                resetDescription: nil)),
            tertiary: nil,
            session: MenuBarLayoutRenderWindow(RateWindow(
                usedPercent: 12,
                windowMinutes: 300,
                resetsAt: nil,
                resetDescription: nil)),
            weekly: MenuBarLayoutRenderWindow(RateWindow(
                usedPercent: 64,
                windowMinutes: 10080,
                resetsAt: nil,
                resetDescription: nil)),
            scopedWeekly: nil,
            scopedWeeklyTitle: nil,
            automatic: MenuBarLayoutRenderWindow(RateWindow(
                usedPercent: 12,
                windowMinutes: 300,
                resetsAt: nil,
                resetDescription: nil)),
            automaticText: nil,
            sessionPace: nil,
            weeklyPace: nil,
            automaticPace: nil,
            runsOut: nil,
            balance: nil,
            costToday: nil,
            cost30d: nil,
            metrics: .unavailable)

        let normalRendered = renderer.render(layout: baseLayout, data: dataWithWeekly, icon: nil, options: options)
        let hoverRendered = renderer.render(
            layout: baseLayout.weeklyHoverPreview(),
            data: dataWithWeekly,
            icon: nil,
            options: options)

        #expect(normalRendered.attributedTitle.string.contains("12%"))
        #expect(hoverRendered.attributedTitle.string.contains("64%"))
    }
}
