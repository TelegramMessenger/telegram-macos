import AppKit
import HarnessCore
import XCTest
import TGUIKit
@testable import AgentHarnessApp

@MainActor
final class SettingsPagesTests: XCTestCase {
    static func setupInProgress() -> SetupProgress {
        let now = Date()
        var setup = SetupProgress(at: now.addingTimeInterval(-150))
        setup.finish(.download, at: now.addingTimeInterval(-105))
        setup.finish(.unpack, at: now.addingTimeInterval(-97))
        setup.begin(.boot, at: now.addingTimeInterval(-97))
        setup.apply(guestLine: "provision: packages ready", at: now.addingTimeInterval(-47))
        setup.apply(guestLine: "provision: installing the agent (v0.23.0)", at: now.addingTimeInterval(-46))
        setup.apply(guestLine: "provision: installing opencode", at: now.addingTimeInterval(-46))
        setup.apply(guestLine: "plugin memory: installing Hindsight", at: now.addingTimeInterval(-40))
        setup.apply(guestLine: "plugin toolbox: installing system packages", at: now.addingTimeInterval(-30))
        setup.apply(guestLine: "provision: agent: Installing dependencies (hash-verified via uv.lock)", at: now.addingTimeInterval(-10))
        return setup
    }

    static let states: [(String, HarnessController.PreviewState)] = {
        var firstRun = HarnessController.PreviewState()
        firstRun.phase = .provisioning
        firstRun.setup = setupInProgress()
        firstRun.progress = 0.35
        var paired = firstRun
        paired.paired = true
        paired.hasModelKey = true
        paired.provider = "chatgpt"
        paired.providerTitle = "ChatGPT"
        paired.model = "gpt-6-astra"
        var ready = paired
        ready.phase = .ready
        ready.setup = nil
        ready.progress = nil
        ready.provisioned = true
        ready.telegramConnected = true
        ready.installedPlugins = ["toolbox", "memory"]
        ready.requestsToday = 42
        var justSetUp = ready
        justSetUp.readyTip = true
        var failed = paired
        failed.phase = .failed
        var stopped = setupInProgress()
        stopped.failSetup("couldn't download the agent installer from raw.githubusercontent.com. If GitHub is blocked on this network, turn on a VPN that covers the whole Mac")
        failed.setup = stopped
        return [("first-run", firstRun), ("setting-up", paired), ("ready", ready), ("just-set-up", justSetUp), ("setup-failed", failed)]
    }()

    private func pages(_ controller: HarnessController) -> [(String, (inout SettingsEntries) -> Void)] {
        let home = HomePageState()
        home.detects = false
        var pages: [(String, (inout SettingsEntries) -> Void)] = [
            ("home", { HomeSettingsPage.build(&$0, controller, home, { _, _ in }, {}) }),
            ("telegram", { TelegramSettingsPage.build(&$0, controller, TelegramPageState(), TelegramActivityFeed(url: URL(fileURLWithPath: "/nonexistent/telegram-actions.log")), {}) }),
            ("telegram-activity", {
                let state = TelegramPageState()
                state.activity = true
                TelegramSettingsPage.build(&$0, controller, state, TelegramActivityFeed(url: URL(fileURLWithPath: "/nonexistent/telegram-actions.log")), {})
            }),
            ("mac", { MacSettingsPage.build(&$0, controller) }),
            ("secrets", { SecretsSettingsPage.build(&$0, controller) }),
            ("memory", { MemorySettingsPage.build(&$0, controller, MemoryPageState(), {}) }),
            ("updates", { UpdatesSettingsPage.build(&$0, controller, {}) }),
            ("model", { ModelSettingsPage.build(&$0, controller, ModelPageState(), {}) })
        ]
        for tab in PluginsPageState.Tab.allCases {
            let state = PluginsPageState()
            state.tab = tab
            pages.append(("plugins-\(tab)", { PluginsSettingsPage.build(&$0, controller, state, { _ in }, {}) }))
        }
        for tab in ComputerTab.allCases {
            pages.append(("computer-\(tab)", { entries in
                controller.computerTab = tab
                ComputerSettingsPage.build(&entries, controller, ComputerPageState(), anchor: { nil }, {})
            }))
        }
        return pages
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
    }

    static func prepareAssets() throws {
        _ = NSApplication.shared
        let assets = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/TGUIKit.xcassets")
        let images = [
            "Icon_SearchField": "search-icon.png",
            "Icon_SearchClear": "ic_delete@1x.png",
            "Icon_Quote": "ic_quote_10.png",
            "Icon_Quote_Collapse": "collapse_16.png",
            "Icon_Quote_Expand": "expand_16.png"
        ]
        for (asset, filename) in images {
            let name = NSImage.Name(asset)
            if NSImage(named: name) == nil {
                let url = assets.appendingPathComponent("\(asset).imageset").appendingPathComponent(filename)
                let image = try XCTUnwrap(NSImage(contentsOf: url), asset)
                XCTAssertTrue(image.setName(name), asset)
            }
        }
    }

    override func tearDown() {
        SettingsSections.override = nil
        super.tearDown()
    }

    private static let pickerCopy = SettingsPickerController.Copy(searchPlaceholder: "Search models", emptyTitle: "No models found", emptySubtitle: "Try a different model or provider name.")

    func testSettingsPickerFiltersByFullIDAndChoosesTheOnlyMatch() throws {
        var chosen: [String] = []
        let picker = SettingsPickerController(title: "Model", options: ["saved/model", "openai/gpt-5-mini", "anthropic/claude-sonnet-5.5", "openai/gpt-5-mini"].map { .init(id: $0, title: $0) }, selectedID: "saved/model", copy: Self.pickerCopy) {
            chosen.append($0)
        }
        let view = try XCTUnwrap(picker.view as? SettingsPickerView)
        XCTAssertTrue(view.emptyState.isHidden)
        XCTAssertEqual(picker.results.map(\.id), ["saved/model", "openai/gpt-5-mini", "anthropic/claude-sonnet-5.5"])

        picker.filter("  MINI OpenAI  ")
        XCTAssertEqual(picker.results.map(\.id), ["openai/gpt-5-mini"])
        _ = picker.returnKeyAction()
        XCTAssertEqual(chosen, ["openai/gpt-5-mini"])

        picker.filter("no matches")
        XCTAssertTrue(picker.results.isEmpty)
        XCTAssertFalse(view.emptyState.isHidden)
        _ = picker.returnKeyAction()
        XCTAssertEqual(chosen, ["openai/gpt-5-mini"])

        picker.filter("")
        XCTAssertTrue(view.emptyState.isHidden)
        XCTAssertEqual(picker.results.count, 3)
    }

    func testSettingsPickerUsesTheStandardHeaderAndSearchFieldAndKeepsTheCurrentModelFirst() throws {
        var chosen: [String] = []
        let picker = SettingsPickerController(title: "Model", options: ([99] + Array(0..<99)).map { .init(id: "provider/model-\($0)", title: "provider/model-\($0)") }, selectedID: "provider/model-99", copy: Self.pickerCopy) {
            chosen.append($0)
        }
        let view = try XCTUnwrap(picker.view as? SettingsPickerView)
        let lastResult = try XCTUnwrap(view.results.item(stableId: "provider/model-98") as? SettingsRowItem)
        XCTAssertGreaterThan(lastResult.title.layoutSize.width, 0, "Offscreen rows must be measured before the picker is presented")
        view.setFrameSize(NSMakeSize(SettingsPickerController.width, SettingsPickerController.height(options: 100) + SettingsPickerController.headerHeight))
        view.layoutSubtreeIfNeeded()
        let search = view.search
        let table = view.results
        let searchItem = table.item(at: 0)
        let searchRow = try XCTUnwrap(table.viewNecessary(at: 0, makeIfNecessary: true))
        searchRow.layoutSubtreeIfNeeded()
        let header = try XCTUnwrap(picker.modalHeader)
        XCTAssertEqual(header.center?.title, "Model")
        XCTAssertEqual(header.left?.isCloseButton, true)
        XCTAssertNil(header.right)
        XCTAssertTrue(picker.dynamicSize)
        XCTAssertEqual(table.frame, view.bounds)
        XCTAssertEqual(table.contentInsets.top, SettingsPickerController.headerHeight)
        XCTAssertTrue(search.isDescendant(of: table))
        XCTAssertEqual(search.frame.height, SettingsSearchField.height)
        XCTAssertEqual(search.frame.minX, 20)
        XCTAssertEqual(search.frame.width, view.bounds.width - 40)
        XCTAssertGreaterThanOrEqual(searchItem.height, search.frame.maxY + 8)
        XCTAssertEqual(table.getBackgroundColor(), presentation.colors.listBackground)
        for index in 1..<(table.count - 1) {
            XCTAssertEqual(table.item(at: index).height, SettingsPickerController.rowHeight)
        }
        XCTAssertEqual(table.item(at: table.count - 1).height, 20, "The gap under the last row matches the side inset")
        XCTAssertEqual(picker.results.first?.id, "provider/model-99")
        XCTAssertEqual(picker.results.count, 100)
        picker.filter("model-99")
        XCTAssertTrue(table.item(at: 0) === searchItem)
        XCTAssertEqual(table.count, 3)
        XCTAssertEqual(table.item(at: 1).height, SettingsPickerController.rowHeight)
        XCTAssertEqual(table.getBackgroundColor(), presentation.colors.listBackground)
        _ = picker.returnKeyAction()
        XCTAssertTrue(chosen.isEmpty)
    }

    func testSettingsPickerGrowsWithItsOptionsUpToEightAndAHalfRows() {
        let row = SettingsPickerController.rowHeight
        XCTAssertEqual(SettingsPickerController.height(options: 1), SettingsPickerController.height(options: 3))
        XCTAssertEqual(SettingsPickerController.height(options: 8) - SettingsPickerController.height(options: 3), row * 5)
        XCTAssertEqual(SettingsPickerController.height(options: 9), SettingsPickerController.height(options: 500))
        XCTAssertEqual(SettingsPickerController.height(options: 9) - SettingsPickerController.height(options: 8), row / 2 - 20)
        XCTAssertEqual(SettingsTheme.inset(SettingsPickerController.width), 20)
        XCTAssertEqual(SettingsTheme.inset(SettingsTheme.contentWidth + 400), 200)
    }

    func testTheTabControlIsAsTallAsTheSearchFieldNotAsTheLargeTelegramOne() throws {
        let table = TableView(frame: NSMakeRect(0, 0, 640, 300))
        let item = SettingsTabsItem(NSMakeSize(640, 0), id: "tabs", titles: ["Saved · 0", "Learned · 0"], selected: 0, choose: { _ in })
        _ = table.addItem(item: item)
        let row = try XCTUnwrap(table.viewNecessary(at: 0, makeIfNecessary: true))
        row.layoutSubtreeIfNeeded()
        let segment = try XCTUnwrap(row.subviews.compactMap { $0 as? GlassSegmentView }.first)
        XCTAssertEqual(segment.frame.height, SettingsSearchField.height)
        XCTAssertLessThan(segment.frame.height, GlassSegmentView.height)
        XCTAssertEqual(item.height, segment.frame.height + 16)
        XCTAssertEqual(segment.frame.minX, SettingsTheme.inset(row.frame.width))
        XCTAssertTrue(segment.itemFrames.allSatisfy { $0.height == segment.frame.height })
    }

    func testFastSettingsPickerCanRestoreFollowingTheMainModel() {
        var chosen: [String] = []
        let picker = SettingsPickerController(title: "Fast model", options: [.init(id: "", title: "Same as main model"), .init(id: "openai/gpt-5-mini", title: "openai/gpt-5-mini")], selectedID: "openai/gpt-5-mini", copy: Self.pickerCopy) {
            chosen.append($0)
        }
        _ = picker.view
        XCTAssertEqual(picker.results.first?.title, "Same as main model")
        picker.filter("same main")
        _ = picker.returnKeyAction()
        XCTAssertEqual(chosen, [""])
    }

    func testSettingsPickerSupportsLanguageLabelsAndLocaleIDs() throws {
        var selected: [String] = []
        let copy = SettingsPickerController.Copy(searchPlaceholder: "Search languages", emptyTitle: "No languages found", emptySubtitle: "Try a language name or locale code.")
        let picker = SettingsPickerController(title: "Language", options: [.init(id: "", title: "Automatic"), .init(id: "en-US", title: "English (United States)"), .init(id: "fr-CA", title: "Français (Canada)")], selectedID: "", copy: copy) {
            selected.append($0)
        }
        let view = try XCTUnwrap(picker.view as? SettingsPickerView)
        XCTAssertEqual(view.search.subviews.compactMap { $0 as? SearchView }.first?.accessibilityLabel(), "Search languages")
        picker.filter("francais")
        XCTAssertEqual(picker.results.map(\.id), ["fr-CA"])
        picker.filter("en-US")
        XCTAssertEqual(picker.results.map(\.title), ["English (United States)"])
        _ = picker.returnKeyAction()
        XCTAssertEqual(selected, ["en-US"])
    }

    func testEveryPageBuildsInEveryKeyStateWithUniqueRows() {
        for open in [false, true] {
            SettingsSections.override = open
            for (state, preview) in SettingsPagesTests.states {
                let controller = HarnessController.preview(preview)
                for (name, build) in pages(controller) {
                    var entries = SettingsEntries()
                    build(&entries)
                    let ids = entries.list.map(\.stableId)
                    XCTAssertFalse(ids.isEmpty, "\(name) \(state) open \(open)")
                    XCTAssertEqual(Set(ids).count, ids.count, "\(name) \(state) open \(open) has duplicate rows: \(Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.keys)")
                }
            }
        }
    }

    func testComputerCardsCollapseToTheirHeaderRow() {
        let controller = HarnessController.preview(SettingsPagesTests.states[2].1)
        controller.computerTab = .overview
        let inside: [AnyHashable] = ["cpus", "storage", "consoleInput", "softwareInput"]
        let headers: [AnyHashable] = ["console", "software"]
        SettingsSections.override = false
        var entries = SettingsEntries()
        ComputerSettingsPage.build(&entries, controller, ComputerPageState(), anchor: { nil }, {})
        var ids = Set(entries.list.map(\.stableId))
        XCTAssertTrue(ids.isDisjoint(with: inside), "\(ids.intersection(inside))")
        XCTAssertTrue(ids.isSuperset(of: headers), "\(Set(headers).subtracting(ids))")
        SettingsSections.override = true
        entries = SettingsEntries()
        ComputerSettingsPage.build(&entries, controller, ComputerPageState(), anchor: { nil }, {})
        ids = Set(entries.list.map(\.stableId))
        XCTAssertTrue(ids.isSuperset(of: inside + headers), "\(Set(inside + headers).subtracting(ids))")
    }

    func testHomeFollowsSetup() {
        let firstRun = HarnessController.preview(SettingsPagesTests.states[0].1)
        var entries = SettingsEntries()
        HomeSettingsPage.build(&entries, firstRun, HomePageState(), { _, _ in }, {})
        let ids = Set(entries.list.map(\.stableId))
        XCTAssertTrue(ids.contains("journey"), "\(ids)")
        XCTAssertFalse(ids.contains("statTelegram"))
        XCTAssertFalse(ids.contains("menuBarOnly") || ids.contains("openAtLogin") || ids.contains("presenceCaption"))
        let ready = HarnessController.preview(SettingsPagesTests.states[2].1)
        entries = SettingsEntries()
        let state = HomePageState()
        state.detects = false
        HomeSettingsPage.build(&entries, ready, state, { _, _ in }, {})
        let readyIds = Set(entries.list.map(\.stableId))
        XCTAssertTrue(readyIds.contains("statTelegram") && readyIds.contains("statSecrets"))
        XCTAssertTrue(readyIds.contains("menuBarOnly") && readyIds.contains("openAtLogin") && readyIds.contains("presenceCaption"))
        XCTAssertFalse(readyIds.contains("journey"))
    }

    func testUpdatesHaveTheirOwnPage() {
        let controller = HarnessController.preview(SettingsPagesTests.states[2].1)
        SettingsSections.override = true
        var entries = SettingsEntries()
        UpdatesSettingsPage.build(&entries, controller, {})
        var ids = Set(entries.list.map(\.stableId))
        let rows: [AnyHashable] = ["agent", "agentAuto", "app", "appAuto"]
        XCTAssertTrue(ids.isSuperset(of: rows), "\(Set(rows).subtracting(ids))")
        SettingsSections.override = false
        entries = SettingsEntries()
        UpdatesSettingsPage.build(&entries, controller, {})
        ids = Set(entries.list.map(\.stableId))
        XCTAssertTrue(ids.isSuperset(of: ["agent", "app"]))
        XCTAssertTrue(ids.isDisjoint(with: ["agentAuto", "appAuto"]), "the Agent and Dictator cards collapse to their header row")
        XCTAssertEqual(Section.groups.first { $0.1.contains(.updates) }?.0, "Other")
        XCTAssertNotNil(SettingsSearch.entries.first { $0.section == .updates })
    }

    func testEveryLogoDrawsAsANativeTile() {
        for id in BrandMarks.slugs.keys.sorted() + BrandMarks.fallbacks.sorted() {
            let style = AppStyle.of(id)
            let tile = SettingsTheme.brand(id, style.symbol, style.color)
            XCTAssertNotNil(tile, id)
            XCTAssertEqual(tile?.width, Int(SettingsTheme.iconSize * 2), id)
        }
    }
}
