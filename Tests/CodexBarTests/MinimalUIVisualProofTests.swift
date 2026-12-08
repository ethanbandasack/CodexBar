import AppKit
import CodexBarCore
import SwiftUI
import Testing
@testable import CodexBar

@MainActor
struct MinimalUIVisualProofTests {
    private static let now = Date(timeIntervalSince1970: 1_793_000_000)

    @Test
    func `dropdown menu keeps only essential footer items at top level and tucks extras into More`() throws {
        let suite = "MinimalUIVisualProofTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let settings = SettingsStore(
            userDefaults: defaults,
            configStore: CodexBarConfigStore(fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("minimal-menu-\(UUID().uuidString).json")),
            zaiTokenStore: NoopZaiTokenStore(),
            syntheticTokenStore: NoopSyntheticTokenStore())
        settings.statusChecksEnabled = false
        settings.refreshFrequency = .manual
        settings.mergeIcons = false
        enableTestProviders([.codex], settings: settings)

        let fetcher = UsageFetcher()
        let store = UsageStore(
            fetcher: fetcher,
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings)
        let controller = StatusItemController(
            store: store,
            settings: settings,
            account: fetcher.loadAccountInfo(),
            updater: DisabledUpdaterController(),
            preferencesSelection: PreferencesSelection(),
            statusBar: NSStatusBar.system)
        defer { controller.releaseStatusItemsForTesting() }

        let menu = NSMenu()
        let sections: [MenuDescriptor.Section] = [
            MenuDescriptor.Section(entries: [
                .action("Usage Dashboard", .dashboard),
                .action("Status Page", .statusPage),
                .action("Switch Account...", .switchAccount(.codex)),
                .text("Service degraded", .secondary),
            ]),
            MenuDescriptor.Section(entries: [
                .action("Refresh", .refresh),
                .action("Settings...", .settings),
                .action("About CodexBar", .about),
                .action("Quit", .quit),
            ]),
        ]
        controller.addActionableSections(sections, to: menu, width: 310, provider: .codex)

        let topTitles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(topTitles.contains("Refresh"))
        #expect(topTitles.contains("Settings..."))
        #expect(topTitles.contains("More"))
        #expect(topTitles.contains("Quit"))
        #expect(!topTitles.contains("Usage Dashboard"))
        #expect(!topTitles.contains("Status Page"))
        #expect(!topTitles.contains("Switch Account..."))
        #expect(!topTitles.contains("About CodexBar"))
        // Active status warnings stay visible at top level rather than hidden inside More.
        #expect(menu.items.contains { $0.toolTip == "Service degraded" })

        let moreItem = try #require(menu.items.first { ($0.representedObject as? String) == "codexbarMoreSubmenu" })
        let moreTitles = Set(moreItem.submenu?.items.map(\.title) ?? [])
        #expect(moreTitles.contains("Usage Dashboard"))
        #expect(moreTitles.contains("Status Page"))
        #expect(moreTitles.contains("Switch Account..."))
        #expect(moreTitles.contains("About CodexBar"))
        #expect(menu.items.last?.title == "Quit")
    }

    @Test
    func `render minimal menu bar and popover card visual proof when requested`() throws {
        guard let dir = ProcessInfo.processInfo.environment["CODEXBAR_MINIMAL_PROOF_DIR"] else {
            return
        }
        let directory = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for dark in [true, false] {
            let suffix = dark ? "dark" : "light"
            try Self.renderMenuBarStrip(
                dark: dark,
                to: directory.appendingPathComponent("menubar-\(suffix).png"))
            try Self.renderPopoverCard(
                dark: dark,
                to: directory.appendingPathComponent("popover-\(suffix).png"))
        }
    }

    private static func renderMenuBarStrip(dark: Bool, to url: URL) throws {
        let renderer = MenuBarLayoutRenderer()
        let appearanceName = dark ? "darkAqua" : "aqua"
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let fixture = MenuBarLayoutRendererTests()

        let samples: [(UsageProvider, Double)] = [
            (.codex, 45),
            (.claude, 78),
            (.gemini, 94),
        ]

        let items: [NSImage] = try samples.map { provider, used in
            let icon = try #require(ProviderBrandIcon.image(for: provider))
            let rendered = renderer.render(
                layout: .defaultLayout,
                data: fixture.data(automaticUsedPercent: used, provider: provider),
                icon: icon,
                options: fixture.options(
                    appearanceName: appearanceName,
                    monospacedDigits: true,
                    showWindowLabels: false))
            return try #require(MenuBarLayoutRenderer.singleLineCompositeStatusImage(
                rendered: rendered,
                appearance: appearance))
        }

        let view = HStack(spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, image in
                Image(nsImage: image)
                    .renderingMode(image.isTemplate ? .template : .original)
                    .foregroundStyle(dark ? Color.white : Color.black)
                    .frame(height: 22)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(dark ? Color(red: 0.12, green: 0.12, blue: 0.13) : Color(red: 0.94, green: 0.94, blue: 0.95))
        .environment(\.colorScheme, dark ? .dark : .light)

        try Self.writePNG(view: view, width: nil, dark: dark, to: url)
    }

    private static func renderPopoverCard(dark: Bool, to url: URL) throws {
        let history = PlanUtilizationSeriesHistory(
            name: .session,
            windowMinutes: 300,
            entries: [22, 38, 45, 72, 64, 84, 52, 91, 48, 35, 68, 79].enumerated().map { idx, pct in
                PlanUtilizationHistoryEntry(
                    capturedAt: Self.now.addingTimeInterval(Double(idx - 12) * 18000),
                    usedPercent: Double(pct),
                    resetsAt: Self.now.addingTimeInterval(Double(idx - 11) * 18000))
            })

        let evolution = UsageEvolutionModel.make(provider: .codex, histories: [history], snapshot: nil)
        let dashboard = InlineUsageDashboardModel(
            accessibilityLabel: "Spend",
            valueStyle: .currencyUSD,
            kpis: [
                .init(title: "Today", value: "$4.20", emphasis: true),
                .init(title: "30d", value: "$68.50", emphasis: false),
            ],
            points: [],
            detailLines: [])

        let model = UsageMenuCardView.Model(
            provider: .codex,
            providerName: "Codex",
            email: "hidden@example.com",
            subtitleText: "2m ago",
            subtitleStyle: .info,
            planText: "Pro",
            metrics: [
                .init(
                    id: "primary",
                    title: "Session",
                    percent: 45,
                    percentStyle: .used,
                    resetText: "Resets in 2h 14m",
                    detailText: nil,
                    detailLeftText: "On pace",
                    detailRightText: "Ignored verbose tail",
                    pacePercent: 42,
                    paceOnTop: true),
                .init(
                    id: "secondary",
                    title: "Weekly",
                    percent: 78,
                    percentStyle: .used,
                    resetText: "Resets Thu 11:00",
                    detailText: nil,
                    detailLeftText: "+14% pace",
                    detailRightText: "Ignored verbose tail",
                    pacePercent: 64,
                    paceOnTop: false),
                .init(
                    id: "tertiary",
                    title: "Sonnet",
                    percent: 94,
                    percentStyle: .used,
                    resetText: "Resets Thu 11:00",
                    detailText: nil,
                    detailLeftText: nil,
                    detailRightText: nil,
                    pacePercent: nil,
                    paceOnTop: true),
            ],
            usageNotes: [],
            openAIAPIUsage: nil,
            inlineUsageDashboard: dashboard,
            usageEvolution: evolution,
            creditsText: nil,
            creditsRemaining: nil,
            creditsProgressPercent: nil,
            creditsScaleText: nil,
            creditsHintText: nil,
            creditsHintCopyText: nil,
            providerCost: nil,
            tokenUsage: nil,
            placeholder: nil,
            progressColor: .green)

        let card = VStack(alignment: .leading, spacing: 0) {
            UsageMenuCardView(model: model, width: 300)
            Divider().padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 6) {
                Self.fakeMenuRow("Refresh", shortcut: "⌘R")
                Self.fakeMenuRow("Settings…", shortcut: "⌘,")
                Self.fakeMenuRow("More", shortcut: "▸")
                Self.fakeMenuRow("Quit", shortcut: "⌘Q")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            .padding(.top, 2)
        }
        .frame(width: 300)
        .background(dark ? Color(red: 0.14, green: 0.14, blue: 0.15) : Color(red: 0.97, green: 0.97, blue: 0.98))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(12)
        .background(dark ? Color.black : Color(white: 0.88))
        .environment(\.colorScheme, dark ? .dark : .light)

        try Self.writePNG(view: card, width: 324, dark: dark, to: url)
    }

    private static func fakeMenuRow(_ title: String, shortcut: String) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Text(shortcut).font(.caption).foregroundStyle(.secondary)
        }
    }

    private static func writePNG(view: some View, width: CGFloat?, dark: Bool, to url: URL) throws {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let fitting = hosting.fittingSize
        let size = NSSize(width: width ?? fitting.width, height: fitting.height)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(ceil(size.width * scale)),
            pixelsHigh: Int(ceil(size.height * scale)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0))
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
    }
}
