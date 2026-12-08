import AppKit
import CodexBarCore
import Foundation

extension MenuBarLayout {
    /// Projects primary/session/automatic quota tokens to weekly while hovering any status item.
    func weeklyHoverPreview() -> MenuBarLayout {
        MenuBarLayout(lines: self.lines.map { line in
            line.map { token in
                switch token {
                case let .percent(window) where window != .spend:
                    .percent(window: .weekly)
                case .lanePercent(lane: .primary):
                    .percent(window: .weekly)
                case let .progressBar(window) where window != .spend:
                    .progressBar(window: .weekly)
                case .pace(window: .session), .pace(window: .automatic):
                    .pace(window: .weekly)
                case .resetCountdown,
                     .windowResetCountdown(window: .session),
                     .windowResetCountdown(window: .automatic):
                    .windowResetCountdown(window: .weekly)
                case .resetAbsolute,
                     .windowResetAbsolute(window: .session),
                     .windowResetAbsolute(window: .automatic):
                    .windowResetAbsolute(window: .weekly)
                default:
                    token
                }
            }
        })
    }
}

/// Lightweight tracking-area owner attached directly to an `NSStatusBarButton` without adding subviews.
@MainActor
final class StatusItemHoverTracker: NSResponder {
    private weak var button: NSStatusBarButton?
    private var trackingArea: NSTrackingArea?
    let buttonID: ObjectIdentifier
    private let onEntered: (ObjectIdentifier) -> Void
    private let onExited: (ObjectIdentifier) -> Void

    init(
        button: NSStatusBarButton,
        onEntered: @escaping (ObjectIdentifier) -> Void,
        onExited: @escaping (ObjectIdentifier) -> Void)
    {
        self.button = button
        self.buttonID = ObjectIdentifier(button)
        self.onEntered = onEntered
        self.onExited = onExited
        super.init()
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil)
        button.addTrackingArea(area)
        self.trackingArea = area
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func detach() {
        if let button = self.button, let area = self.trackingArea {
            button.removeTrackingArea(area)
        }
        self.trackingArea = nil
        self.button = nil
    }

    override func mouseEntered(with event: NSEvent) {
        self.onEntered(self.buttonID)
    }

    override func mouseExited(with event: NSEvent) {
        self.onExited(self.buttonID)
    }
}

/// Coordinates global weekly preview across all visible CodexBar status items whenever any one icon is hovered.
@MainActor
final class MenuBarWeeklyHoverCoordinator {
    static let exitGraceDuration: Duration = .milliseconds(120)
    static let horizontalHitPadding: CGFloat = 6
    static let verticalHitPadding: CGFloat = 2

    private(set) var isWeeklyPreviewActive = false
    private var hoveredButtonIDs: Set<ObjectIdentifier> = []
    private var trackers: [ObjectIdentifier: StatusItemHoverTracker] = [:]
    private var exitGraceTask: Task<Void, Never>?
    private nonisolated(unsafe) var globalMouseMonitor: Any?
    private nonisolated(unsafe) var localMouseMonitor: Any?

    var isEnabled: () -> Bool
    var visibleButtonScreenFrames: () -> [NSRect]
    var currentMouseLocation: () -> NSPoint
    var sleep: @MainActor (Duration) async throws -> Void
    var installEventMonitors: Bool
    var onActiveChanged: (Bool) -> Void

    init(
        isEnabled: @escaping () -> Bool = { true },
        visibleButtonScreenFrames: @escaping () -> [NSRect] = { [] },
        currentMouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation },
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        installEventMonitors: Bool = !SettingsStore.isRunningTests,
        onActiveChanged: @escaping (Bool) -> Void)
    {
        self.isEnabled = isEnabled
        self.visibleButtonScreenFrames = visibleButtonScreenFrames
        self.currentMouseLocation = currentMouseLocation
        self.sleep = sleep
        self.installEventMonitors = installEventMonitors
        self.onActiveChanged = onActiveChanged
    }

    deinit {
        self.exitGraceTask?.cancel()
        if let monitor = self.globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = self.localMouseMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func attach(to button: NSStatusBarButton) {
        let id = ObjectIdentifier(button)
        guard self.trackers[id] == nil else { return }
        self.trackers[id] = StatusItemHoverTracker(
            button: button,
            onEntered: { [weak self] enteredID in
                self?.handleMouseEntered(buttonID: enteredID)
            },
            onExited: { [weak self] exitedID in
                self?.handleMouseExited(buttonID: exitedID)
            })
    }

    func detach(from button: NSStatusBarButton) {
        let id = ObjectIdentifier(button)
        self.trackers.removeValue(forKey: id)?.detach()
        if self.hoveredButtonIDs.remove(id) != nil, self.hoveredButtonIDs.isEmpty, self.isWeeklyPreviewActive {
            self.scheduleExitCheck()
        }
    }

    func handleMouseEntered(buttonID: ObjectIdentifier) {
        guard self.isEnabled() else { return }
        self.exitGraceTask?.cancel()
        self.exitGraceTask = nil
        self.hoveredButtonIDs.insert(buttonID)
        self.setWeeklyPreviewActive(true)
    }

    func handleMouseExited(buttonID: ObjectIdentifier) {
        self.hoveredButtonIDs.remove(buttonID)
        guard self.isWeeklyPreviewActive, self.hoveredButtonIDs.isEmpty else { return }
        self.scheduleExitCheck()
    }

    func handleMouseMoved(to point: NSPoint) {
        guard self.isWeeklyPreviewActive else { return }
        let frames = self.visibleButtonScreenFrames()
        guard !frames.isEmpty else {
            self.clear(notify: true)
            return
        }
        if Self.isPoint(
            point,
            insideAnyOf: frames,
            horizontalPadding: Self.horizontalHitPadding,
            verticalPadding: Self.verticalHitPadding)
        {
            self.exitGraceTask?.cancel()
            self.exitGraceTask = nil
            return
        }
        // Moving vertically out of the menu bar band reverts immediately instead of waiting for the grace timer.
        let insideMenuBarBand = frames.contains { frame in
            point.y >= frame.minY - 4 && point.y <= frame.maxY + 4
        }
        if !insideMenuBarBand {
            self.clear(notify: true)
            return
        }
        self.hoveredButtonIDs.removeAll()
        if self.exitGraceTask == nil {
            self.scheduleExitCheck()
        }
    }

    func clear(notify: Bool) {
        self.exitGraceTask?.cancel()
        self.exitGraceTask = nil
        self.hoveredButtonIDs.removeAll()
        self.setWeeklyPreviewActive(false, notify: notify)
    }

    func teardown() {
        self.clear(notify: false)
        for tracker in self.trackers.values {
            tracker.detach()
        }
        self.trackers.removeAll(keepingCapacity: false)
    }

    #if DEBUG
    func waitForExitGraceTaskForTesting() async {
        await self.exitGraceTask?.value
    }
    #endif

    static func isPoint(
        _ point: NSPoint,
        insideAnyOf rects: [NSRect],
        horizontalPadding: CGFloat = MenuBarWeeklyHoverCoordinator.horizontalHitPadding,
        verticalPadding: CGFloat = MenuBarWeeklyHoverCoordinator.verticalHitPadding) -> Bool
    {
        rects.contains { rect in
            rect.insetBy(dx: -horizontalPadding, dy: -verticalPadding).contains(point)
        }
    }

    private func scheduleExitCheck() {
        self.exitGraceTask?.cancel()
        let sleep = self.sleep
        self.exitGraceTask = Task { @MainActor [weak self] in
            do {
                try await sleep(Self.exitGraceDuration)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.exitGraceTask = nil
            guard self.isWeeklyPreviewActive, self.hoveredButtonIDs.isEmpty else { return }
            let frames = self.visibleButtonScreenFrames()
            if !frames.isEmpty,
               Self.isPoint(
                   self.currentMouseLocation(),
                   insideAnyOf: frames,
                   horizontalPadding: Self.horizontalHitPadding,
                   verticalPadding: Self.verticalHitPadding)
            {
                return
            }
            self.setWeeklyPreviewActive(false)
        }
    }

    private func setWeeklyPreviewActive(_ active: Bool, notify: Bool = true) {
        if active {
            self.startMouseMonitorsIfNeeded()
        } else {
            self.stopMouseMonitors()
        }
        guard self.isWeeklyPreviewActive != active else { return }
        self.isWeeklyPreviewActive = active
        if notify {
            self.onActiveChanged(active)
        }
    }

    private func startMouseMonitorsIfNeeded() {
        guard self.installEventMonitors else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if self.globalMouseMonitor == nil {
            self.globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.handleMouseMoved(to: self.currentMouseLocation())
                }
            }
        }
        if self.localMouseMonitor == nil {
            self.localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.handleMouseMoved(to: self.currentMouseLocation())
                }
                return event
            }
        }
    }

    private func stopMouseMonitors() {
        if let monitor = self.globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            self.globalMouseMonitor = nil
        }
        if let monitor = self.localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            self.localMouseMonitor = nil
        }
    }
}

extension StatusItemController {
    var isMenuBarWeeklyHoverActive: Bool {
        self.menuBarWeeklyHover.isWeeklyPreviewActive
    }

    func makeMenuBarWeeklyHoverCoordinator() -> MenuBarWeeklyHoverCoordinator {
        MenuBarWeeklyHoverCoordinator(
            isEnabled: { [weak self] in
                guard let self else { return false }
                return !self.hasPreparedForAppShutdown && self.openMenus.isEmpty
            },
            visibleButtonScreenFrames: { [weak self] in
                self?.visibleStatusItemButtonScreenFrames() ?? []
            },
            onActiveChanged: { [weak self] _ in
                self?.refreshIconsForWeeklyHoverChange()
            })
    }

    func installMenuBarHoverTracking(on item: NSStatusItem) {
        guard let button = item.button else { return }
        self.menuBarWeeklyHover.attach(to: button)
    }

    func removeMenuBarHoverTracking(from item: NSStatusItem) {
        guard let button = item.button else { return }
        self.menuBarWeeklyHover.detach(from: button)
    }

    func clearMenuBarWeeklyHover(updateIcons: Bool) {
        self.menuBarWeeklyHover.clear(notify: updateIcons)
    }

    func teardownMenuBarWeeklyHover() {
        self.menuBarWeeklyHover.teardown()
    }

    func effectiveMenuBarLayout(
        resolution: MenuBarLayoutResolution,
        data: MenuBarLayoutRenderData) -> MenuBarLayout
    {
        guard self.isMenuBarWeeklyHoverActive, data.weekly != nil else {
            return resolution.layout
        }
        return resolution.layout.weeklyHoverPreview()
    }

    func menuBarWeeklyHoverWindow(
        for provider: UsageProvider,
        snapshot: UsageSnapshot?,
        now: Date = Date()) -> RateWindow?
    {
        let windows = self.store.menuBarLayoutWindows(
            provider: provider,
            snapshot: snapshot,
            includeLocalDerivedData: !self.menuBarUsageSource(for: provider).isFleet,
            now: now)
        guard let weekly = windows.weekly, !weekly.isSyntheticPlaceholder else { return nil }
        return weekly
    }

    func refreshIconsForWeeklyHoverChange() {
        #if DEBUG
        guard !self.isReleasedForTesting else { return }
        #endif
        let phase: Double? = self.activeLoadingAnimationPhase()
        if self.shouldMergeIcons {
            self.applyIcon(phase: phase)
        } else {
            for instanceID in self.statusItems.keys {
                if let provider = instanceID.firstPartyProvider {
                    self.applyIcon(for: provider, phase: phase)
                }
            }
        }
    }

    private func visibleStatusItemButtonScreenFrames() -> [NSRect] {
        let items: [NSStatusItem] = self.shouldMergeIcons
            ? [self.statusItem]
            : Array(self.statusItems.values)
        return items.compactMap { item in
            guard item.isVisible, let button = item.button, let window = button.window else { return nil }
            let rectInWindow = button.convert(button.bounds, to: nil)
            return window.convertToScreen(rectInWindow)
        }
    }
}
