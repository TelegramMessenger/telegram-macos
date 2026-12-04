// Legacy behaviour of Storage Usage (StorageUsageController.swift: storageUsageControllerEntries, the rows, S-434; StorageUsageView, StorageUsageController and showOutOfMemoryWarning, the shell, S-435), each asserted below:
// 1. Nothing is shown until the statistics are known (meta ready) (testWaitsForTheStatistics).
// 2. The chart orders photos, videos, files, music, stickers, avatars and misc by size, largest first; stories never get a slice. With six or more categories the three smallest are grouped as Other, inserted where the first of them would be (testChartGroupsTheSmallestAsOther).
// 3. Slices of deselected categories, of the grouped ones while Other is closed and of Other while it is open are 0; a grey remainder (count 0, or the whole total when nothing is selected) closes the ring; counts go through optimizeArray(minPercent: 0.01) (testChartGroupsTheSmallestAsOther, testRevealedOtherShowsItsCategories, testDeselectedCategoriesLeaveTheChart).
// 4. Each listed slice has the badge "<%.02f%>  <title>  <size>" with the size bold in the category colour; grouped slices while Other is closed have none (testChartGroupsTheSmallestAsOther).
// 5. The chart's centre text is the selected size, "Empty" when nothing is selected, and nothing for one chat's screen (testDeselectedCategoriesLeaveTheChart, testOneChatShowsItsAvatarTitleAndCacheShare).
// 6. Clicking a slice (legacy selectCategory): selects only that category (Other with its grouped categories); clicking the only selected one selects everything again; clicking a deselected one deselects everything; the grey remainder does nothing (testChartClickSelectsTheCategory).
// 7. The usage line: "Telegram uses %@ of your device storage" (%.02f of the device size, at most 100 %), "less than 0.01%" below it; for one chat its name as the header and its share of the whole cache, "less than 1%" below 0.01; the bar is max(0.03, share) wide and hidden without a share (testUsageLine, testOneChatShowsItsAvatarTitleAndCacheShare).
// 8. Category rows follow the chart order with Other last while closed; an open Other lists the grouped ones indented by 32 pt with their separators; rows show "<title> <%.01f%>" (or "<0.1%") of the selected size only while selected, and the size (testChartGroupsTheSmallestAsOther, testRevealedOtherShowsItsCategories).
// 9. Clicking a row toggles its category, clicking Other opens or closes the group (legacy toggleOther), clicking a checkbox always toggles that category (testRowsAndCheckboxes).
// 10. Toggling (legacy toggleCategory): Other deselects or selects all its grouped categories with it; a grouped category deselected deselects Other, and Other is selected again once no grouped category is deselected; other categories toggle alone (testToggleMaths).
// 11. The clear button reads "Clear Entire Cache <size>" with everything selected, "Clear Selected <size>" otherwise, and is disabled without a size (testClearButton).
// 12. Clicking it (legacy clearAll) asks first: the app name, "StorageUsage.Clear.Confirm.Info", "Clear Entire Cache" when no category but Other is deselected, else "Clear Selected"; the selected categories, the all flag and the size are taken at the click; agreeing clears those categories (storageUsageScreen.clearAll(ids, all): clearStorage(peerId:categories:), the widget cache when all, cleared = all, selection ended), selects every category again and shows "<size> freed on your Device!" when the size is above 0; cancelling does nothing (testClearButton, testClearAllConfirmation).
// 13. When the refresh after a clear finishes (legacy updateStats): one chat's screen that was cleared completely goes back, the global one scrolls to the top; otherwise nothing (testRefreshedAfterClearing). The library refreshes the stats and hides the cleared chat on the screen it was opened from.
// 14. After clearing, without statistics for the chat or with nothing cached, the cleared check and "Storage Cleared" replace the chart (testClearedState).
// 15. The maximum cache size slider shows 5GB, 16GB, 32GB and No Limit at the saved limit (unknown limits as No Limit) and saves the picked one (storageUsageScreen.limit: updateCacheStorageSettingsInteractively) (testCacheLimit).
// 16. The four Keep Media rows show their period (1 day, 1 week, 1 month, Never) and their exception count; clicking one opens the period menu: 1 day, 1 week, 1 month (not for stories), Forever, then a separator and the exceptions item (add or report icon, not for stories); a period runs storageUsageScreen.keepMedia, the exceptions item storageUsageScreen.exceptions (pushes DataStorageExceptions) (testKeepMediaMenus).
// 17. Limit and Keep Media are only on the global screen (testOneChatShowsItsAvatarTitleAndCacheShare).
// 18. The Chats/Media/Files/Music/Voice block comes last when there is something to show, as tall as the viewport (meta heightState) minus 64 pt (testSegmentsBlock).
// 19. The title is "Storage Usage"; analytics settings.storage_usage (the host passes settings.storage_usage.chat for one chat) (testTitleBarAndKeys).
// 20. The bar button reads Edit, and Done while editing (selection started from the bar, a chat's checkbox or a file's Select); clicking it starts or ends editing; ending deselects everything (storageUsageScreen.setEditing) (testTitleBarAndKeys).
// 21. Return starts or ends editing when there is something to select (one chat: cached files; global: cached files and chats) and does nothing otherwise; Escape ends editing while editing and otherwise goes back (ui.pass); other keys pass (testTitleBarAndKeys).
// 22. While editing with a chat or file selected, a glass button at the bottom reads "Clear Selected <size>" (disabled "Clear Selected" at 0 bytes, empty before the stats) (testSelectPanel).
// 23. Clicking it (legacy clearSelected) asks first ("StorageUsage.Clear.Confirm.Info", "Clear Selected"), then clears the selection (storageUsageScreen.clearSelected: clearStorage(peerIds:includeMessages:excludeMessages:), the chats and files leave the lists, selection ended) and shows "<size> freed on your Device!" with the size taken at the click (testSelectPanel).
// 24. showOutOfMemoryWarning stays the system NSAlert sheet (OK, Data and Storage; Data and Storage opens this screen); it has no Loom screen (StorageUsageLoomLibrary).
// Not ported: lines 914-937 (a CHATS list) can't show, since state.segments always holds .peers when there are peers on the global screen; showOutOfMemoryWarning's third response (1002, system storage settings) can't happen with two buttons.
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class StorageUsageFlowTests: XCTestCase {
    private final class Harness {
        var calls: [String] = []
        var captionWidths: [Double] = []
        var push: ((Value) -> Void)?
        var value: Value = .null
        var menu: (items: [LoomMenuItem], pick: (Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("storageUsageScreen.state") { [unowned self] _, _, update in
                self.push = update
                if self.value != .null { update(self.value) }
                return { [weak self] in self?.push = nil }
            }
            libraries.implement("storageUsageScreen.size") { args in .string("\(args[0].asInt ?? -1) B") }
            libraries.implement("storageUsageScreen.textWidth") { [unowned self] args in
                guard let maxWidth = args.dropFirst().first?.asDouble else { return .int(300) }
                self.captionWidths.append(maxWidth)
                return .int(maxWidth <= 220 ? 186 : 300)
            }
            libraries.implement("storageUsageScreen.headerText") { args in
                func spans(_ text: String) -> Value { .list([.record(["text": .string(text)])]) }
                let subtitle = args[1].text.replacingOccurrences(of: "**", with: "")
                let measuredWidth = (args[2].asDouble ?? 0) <= 220 ? 184 : 300
                return .record([
                    "title": spans(args[0].text), "subtitle": spans(subtitle),
                    "subtitleWidth": .int(measuredWidth), "spokenSubtitle": .string(subtitle),
                ])
            }
            for name in ["setEditing", "clearAll", "clearSelected", "scrollTop", "limit", "keepMedia", "exceptions"] {
                libraries.implementAction("storageUsageScreen." + name) { [unowned self] args, _ in
                    self.calls.append(([name] + args.map { $0.asList.map { "[" + $0.map(\.text).joined(separator: ",") + "]" } ?? $0.text }).joined(separator: " "))
                }
            }
            libraries.implementAction("ui.confirm") { [unowned self] args, _ in
                self.calls.append("confirm " + args[0].text + " " + (args[1] == .null ? "nil" : args[1].text) + " " + args[2].text + " " + args[3].text)
            }
            libraries.implementAction("ui.toast") { [unowned self] args, _ in self.calls.append("toast " + args[0].text) }
            libraries.implementAction("navigate.back") { [unowned self] _, _ in self.calls.append("back") }
            libraries.implementAction("ui.pass") { [unowned self] _, _ in self.calls.append("pass") }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                self.menu = (LoomMenuItem.parse(args[1]), { call.send(args[0].text, [$0]) })
            }
        }

        func pick(_ index: Int) throws {
            let menu = try XCTUnwrap(menu)
            menu.pick(try XCTUnwrap(menu.items.dropFirst(index).first).reply)
            let delivered = XCTestExpectation(description: "Loom event delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
        }
    }

    private static let english = DefaultEnvironment(strings: [
        "StorageUsage.Controller.UsageText": "Telegram uses **%1$@** of your device storage.",
        "StorageUsage.Controller.UsageLessThan": "Telegram uses less than %1$@ of your device storage.",
        "StorageUsage.TelegramUsage.Text.Peer": "This chat uses **%1$@** of your Telegram Cache.",
        "StorageUsage.TelegramUsage.Empty.Peer": "This chat uses less than %@ of your Telegram Cache.",
        "StorageUsage.KeepMedia.Exceptions_other": "%d exceptions",
        "Timer.Days_other": "%d days", "Timer.Weeks_other": "%d weeks", "Timer.Months_other": "%d months",
        "StorageUsage.Selected.ClearPart": "Clear Selected %@", "StorageUsage.ClearedText": "%@ freed on your Device!",
        "StorageUsage.ClearButtonItem.Selected": "%1$@ selected",
    ])

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("DataUsageUI/Sources/DataUsageUI/Loom/storage.usage.loom"), encoding: .utf8)
    }

    private func document(_ h: Harness) throws -> Document {
        try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
    }

    private func runtime(_ h: Harness, viewport: Int = 800, unselected: [String] = [], revealed: Bool = false) throws -> LoomRuntime {
        let doc = try document(h)
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        let runtime = LoomRuntime(document: doc, environment: Self.english, initialState: ["viewport": .int(viewport), "width": .int(600), "unselected": .list(unselected.map { .string($0) }), "otherRevealed": .bool(revealed)], libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private static let sizes: [(String, Int)] = [("photos", 1240), ("videos", 3410), ("files", 251), ("music", 80), ("stickers", 12), ("avatars", 3), ("misc", 1)]

    private static func data(_ categories: [(String, Int)] = sizes, peer: String = "", title: String = "", cleared: Bool = false, hasStats: Bool = true, allTotal: Int = 0, device: Int = 100_000, limit: Int = 16, keep: [String: Int] = [:], exceptions: [String: Int] = [:], segments: Bool = false, editing: Bool = false, selecting: Bool = false, selectedBytes: Int = 0, hasMessages: Bool = false, hasPeers: Bool = false) -> Value {
        let ids = ["privateChats", "groups", "channels", "stories"]
        return .record([
            "ready": .bool(true), "peer": .string(peer), "avatar": .string(peer.isEmpty ? "" : "peer:" + peer), "title": .string(title),
            "cleared": .bool(cleared), "hasStats": .bool(hasStats), "total": .int(categories.reduce(0) { $0 + $1.1 }), "allTotal": .int(allTotal), "device": .int(device),
            "categories": .list(categories.map { .record(["id": .string($0.0), "bytes": .int($0.1)]) }),
            "limit": .int(limit),
            "keep": .record(Dictionary(uniqueKeysWithValues: ids.map { ($0, Value.int(keep[$0] ?? 2147483647)) })),
            "exceptions": .record(Dictionary(uniqueKeysWithValues: ids.map { ($0, Value.int(exceptions[$0] ?? 0)) })),
            "segments": .bool(segments), "editing": .bool(editing), "selecting": .bool(selecting), "selectedBytes": .int(selectedBytes),
            "hasMessages": .bool(hasMessages), "hasPeers": .bool(hasPeers),
        ])
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, { $0.style.id == id }).first
    }

    private func ids(_ runtime: LoomRuntime, prefix: String) -> [String] {
        elements(runtime, { $0.style.id.hasPrefix(prefix) }).map { String($0.style.id.dropFirst(prefix.count)) }
    }

    private func texts(_ element: Element?) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) {
            if e.kind == .text { out.append(e.style.spans == .null ? e.style.text : LoomSpans.plainText(e.style.spans)) }
            e.children.forEach(visit)
        }
        element.map(visit)
        return out
    }

    private func allTexts(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        return texts(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
    }

    private func checkboxImage(_ id: String) -> String {
        switch id {
        case "photos": return "icon.settingsCheckboxSelected:#5ac8fa"
        case "videos": return "icon.settingsCheckboxSelected:#3478f6"
        case "files": return "icon.settingsCheckboxSelected:#34c759"
        case "music": return "icon.settingsCheckboxSelected:#ff2d55"
        case "other": return "icon.settingsCheckboxSelected:#c4c4c6"
        case "stickers": return "icon.settingsCheckboxSelected:#5856d6"
        case "avatars": return "icon.settingsCheckboxSelected:#af52de"
        case "misc": return "icon.settingsCheckboxSelected:#ff9500"
        default: return "icon.settingsCheckboxSelected:#3478f6"
        }
    }

    private func tapCheckbox(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, "category." + id), id)
        let target = checkboxImage(id)
        var box: Element?
        func visit(_ e: Element) { if box == nil, e.style.checkmark == target { box = e }; e.children.forEach(visit) }
        visit(row)
        let check = try XCTUnwrap(box, "checkbox " + id)
        runtime.perform(action: try XCTUnwrap(check.style.onTap), on: check)
    }

    private func barTitle(_ runtime: LoomRuntime) -> Value? {
        guard case let .record(bar)? = runtime.value(of: "bar") else { return nil }
        return bar["title"]
    }

    private static func list(_ ids: [String]) -> Value { .list(ids.map { .string($0) }) }

    private func unselected(_ runtime: LoomRuntime) -> Set<String> {
        Set((runtime.value(of: "unselected")?.asList ?? []).map(\.text))
    }

    private func pie(_ runtime: LoomRuntime) -> [LoomRecord] {
        guard let chart = elements(runtime, { $0.kind == .pieChart }).first, let list = chart.style.steps.asList else { return [] }
        return list.compactMap { if case let .record(r) = $0 { return r } else { return nil } }
    }

    private func pieText(_ runtime: LoomRuntime) -> String? {
        elements(runtime, { $0.kind == .pieChart }).first?.style.text
    }

    private func badge(_ slice: LoomRecord) -> [String] {
        (slice["badge"]?.asList ?? []).map { span -> String in
            guard case let .record(r) = span else { return "" }
            return (r["text"]?.text ?? "") + "|" + (r["weight"]?.text ?? "") + "|" + (r["color"]?.text ?? "")
        }
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testWaitsForTheStatistics() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertTrue(pie(runtime).isEmpty)
        XCTAssertNil(element(runtime, "limit"))
        h.push?(Self.data())
        XCTAssertFalse(pie(runtime).isEmpty)
        XCTAssertNotNil(element(runtime, "limit"))
    }

    func testChartGroupsTheSmallestAsOther() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h)
        let slices = pie(runtime)
        XCTAssertEqual(slices.map { $0["id"]?.text ?? "" }, ["videos", "photos", "files", "music", "other", "stickers", "avatars", "misc", "empty"])
        XCTAssertEqual(slices.map { $0["count"]?.asInt ?? -1 }, [3407, 1237, 248, 77, 46, 0, 0, 0, 0], "optimizeArray raises Other to 1 % and takes the difference from every slice")
        XCTAssertEqual(slices.map { $0["color"]?.text ?? "" }, ["#3478f6", "#5ac8fa", "#34c759", "#ff2d55", "#c4c4c6", "#5856d6", "#af52de", "#ff9500", "listGray@0.2"])
        XCTAssertEqual(slices[0]["particle"]?.text, "icon.storageUsage.particle.videos")
        XCTAssertEqual(slices[8]["particle"], .null)
        XCTAssertEqual(badge(slices[0]), ["68.24%|medium|", "  ||", "StorageUsage.Category.Videos||", "  ||", "3410 B|bold|#3478f6"])
        XCTAssertEqual(badge(slices[4]), ["0.32%|medium|", "  ||", "StorageUsage.Category.Other||", "  ||", "16 B|bold|#c4c4c6"])
        XCTAssertEqual(slices[5]["badge"], .null, "grouped categories have no badge while Other is closed")
        XCTAssertEqual(slices[8]["badge"], .null)
        XCTAssertEqual(pieText(runtime), "4997 B")
        XCTAssertEqual(ids(runtime, prefix: "category."), ["videos", "photos", "files", "music", "other"])
        XCTAssertEqual(texts(element(runtime, "category.videos")), ["StorageUsage.Category.Videos 68.2%", "3410 B"])
        XCTAssertEqual(texts(element(runtime, "category.other")), ["StorageUsage.Category.Other 0.3%", "16 B"])
        let chevrons = elements(runtime, { $0.style.image.hasPrefix("icon.networkUsage.chevron") }).map { $0.style.image }
        XCTAssertEqual(chevrons, ["icon.networkUsage.chevronDown"])
    }

    func testRevealedOtherShowsItsCategories() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h, revealed: true)
        let slices = pie(runtime)
        XCTAssertEqual(slices.map { $0["id"]?.text ?? "" }, ["videos", "photos", "files", "music", "other", "stickers", "avatars", "misc", "empty"])
        XCTAssertEqual(slices.map { $0["count"]?.asInt ?? -1 }, [3396, 1226, 237, 66, 0, 35, 35, 35, 0])
        XCTAssertEqual(badge(slices[5]).last, "12 B|bold|#5856d6")
        XCTAssertEqual(ids(runtime, prefix: "category."), ["videos", "photos", "files", "music", "other", "stickers", "avatars", "misc"])
        XCTAssertEqual(texts(element(runtime, "category.misc")), ["StorageUsage.Category.Miscellaneous <0.1%", "1 B"])
        let checkInset = { (id: String) in self.elements(runtime, { $0.style.checkmark == self.checkboxImage(id) }).first?.style.padding.leading }
        XCTAssertEqual(checkInset("stickers"), 32, "grouped rows are indented")
        XCTAssertEqual(checkInset("videos"), 0)
        XCTAssertEqual(elements(runtime, { $0.style.image == "icon.networkUsage.chevronUp" }).count, 1)
        let separators = elements(runtime, { $0.kind == .divider }).map { $0.style.padding.leading }
        XCTAssertEqual(Array(separators.prefix(8)), [10, 10, 10, 10, 10, 10, 10, 10])
    }

    func testDeselectedCategoriesLeaveTheChart() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h, unselected: ["videos", "music"])
        let slices = pie(runtime)
        XCTAssertEqual(slices.map { $0["count"]?.asInt ?? -1 }.prefix(5), [0, 1240, 251, 0, 16])
        XCTAssertEqual(pieText(runtime), "1507 B")
        XCTAssertEqual(texts(element(runtime, "category.videos")), ["StorageUsage.Category.Videos", "3410 B"], "no share for a deselected row")
        XCTAssertEqual(texts(element(runtime, "category.photos")), ["StorageUsage.Category.Photos 82.3%", "1240 B"])
        runtime.set("unselected", Self.list(["photos", "videos", "files", "music", "other", "stickers", "avatars", "misc", "stories"]))
        XCTAssertEqual(pieText(runtime), "StorageUsage.SelectedMedia.Empty")
        XCTAssertEqual(pie(runtime).last?["count"]?.asInt, 4997, "the grey ring is the whole cache when nothing is selected")
    }

    func testChartClickSelectsTheCategory() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h)
        func click(_ id: String) throws {
            let chart = try XCTUnwrap(elements(runtime, { $0.kind == .pieChart }).first)
            runtime.perform(action: try XCTUnwrap(chart.style.onChange), on: chart, arguments: [.string(id)])
        }
        let every = ["photos", "videos", "files", "music", "stickers", "avatars", "misc", "other"]
        try click("photos")
        XCTAssertEqual(unselected(runtime), Set(every).subtracting(["photos"]), "only photos stays selected")
        try click("photos")
        XCTAssertEqual(unselected(runtime), [], "clicking the only selected category selects everything again")
        try click("empty")
        XCTAssertEqual(unselected(runtime), [], "the grey remainder does nothing")
        try click("other")
        XCTAssertEqual(unselected(runtime), ["photos", "videos", "files", "music"], "Other keeps its grouped categories")
        runtime.set("unselected", Self.list(["videos"]))
        try click("videos")
        XCTAssertEqual(unselected(runtime), Set(every), "a deselected category deselects everything (legacy)")
        XCTAssertEqual(h.calls, [])
    }

    func testUsageLine() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h)
        XCTAssertTrue(allTexts(runtime).contains("StorageUsage.Header"))
        let subtitle = "Telegram uses 5.00% of your device storage."
        XCTAssertTrue(allTexts(runtime).contains(subtitle))
        func bars() -> [Element] {
            elements(runtime, { $0.kind == .media && $0.style.image == "storageUsage:progress" })
        }
        let bar = try XCTUnwrap(bars().first)
        XCTAssertEqual(bar.style.width, 260)
        XCTAssertEqual(bar.style.height, 4)
        XCTAssertEqual(bar.style.value, 0.04997, accuracy: 0.000001)
        XCTAssertEqual(bar.style.accessibilityRole, "none")
        let header = try XCTUnwrap(elements(runtime, { $0.style.accessibilityLabel == "StorageUsage.Header" }).first)
        XCTAssertEqual(header.style.accessibilityRole, "group")
        XCTAssertEqual(header.style.accessibilityValue, .string(subtitle))
        let headerTexts = elements(runtime, { element in
            element.kind == .text && ["StorageUsage.Header", subtitle].contains(LoomSpans.plainText(element.style.spans))
        })
        XCTAssertEqual(headerTexts.map { $0.style.accessibilityRole }, ["none", "none"])
        runtime.set("width", .int(280))
        XCTAssertEqual(bars().first?.style.width, 144)
        h.push?(Self.data(device: 100_000_000))
        XCTAssertTrue(allTexts(runtime).contains("Telegram uses less than 0.01% of your device storage."))
        XCTAssertEqual(bars().first?.style.value, 0.03)
        h.push?(Self.data(device: 0))
        XCTAssertTrue(bars().isEmpty, "no bar without the device size")
        XCTAssertFalse(allTexts(runtime).contains { $0.hasPrefix("Telegram uses") }, "no usage line without the device size")
    }

    func testOneChatShowsItsAvatarTitleAndCacheShare() throws {
        let h = Harness()
        h.value = Self.data([("photos", 300), ("videos", 700)], peer: "42", title: "Alice", allTotal: 4000)
        let runtime = try runtime(h)
        XCTAssertEqual(elements(runtime, { $0.style.image == "peer:42" }).first?.style.width, 70)
        XCTAssertEqual(pieText(runtime), "")
        XCTAssertTrue(allTexts(runtime).contains("Alice"))
        XCTAssertTrue(allTexts(runtime).contains("This chat uses **25.00%** of your Telegram Cache."))
        func bars() -> [Element] {
            elements(runtime, { $0.kind == .media && $0.style.image == "storageUsage:progress" })
        }
        let bar = try XCTUnwrap(bars().first)
        XCTAssertEqual(bar.style.width, 260)
        XCTAssertEqual(bar.style.height, 4)
        XCTAssertEqual(bar.style.value, 0.25)
        XCTAssertEqual(bar.style.accessibilityRole, "none")
        XCTAssertTrue(elements(runtime, { $0.kind == .rect && $0.style.height == 4 }).isEmpty)
        XCTAssertNil(element(runtime, "limit"))
        XCTAssertNil(element(runtime, "keep.privateChats"))
        XCTAssertEqual(h.captionWidths.last, 540)
        runtime.set("width", .int(280))
        XCTAssertEqual(bars().first?.style.width, 146)
        XCTAssertEqual(bars().first?.style.value, 0.25)
        XCTAssertEqual(h.captionWidths.last, 220)
        h.push?(Self.data([("photos", 300), ("videos", 700)], peer: "42", title: "Alice", allTotal: 100_000_000))
        XCTAssertTrue(allTexts(runtime).contains("This chat uses less than 1% of your Telegram Cache."))
        XCTAssertEqual(bars().first?.style.value, 0.03)
        h.push?(Self.data([("photos", 300), ("videos", 700)], peer: "42", title: "Alice", allTotal: 0))
        XCTAssertTrue(bars().isEmpty)
    }

    func testRowsAndCheckboxes() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h)
        try tap(runtime, "category.photos")
        XCTAssertEqual(unselected(runtime), ["photos"])
        try tap(runtime, "category.other")
        XCTAssertEqual(runtime.value(of: "otherRevealed"), .bool(true), "clicking Other opens the group")
        try tap(runtime, "category.other")
        XCTAssertEqual(runtime.value(of: "otherRevealed"), .bool(false))
        try tapCheckbox(runtime, "other")
        XCTAssertEqual(unselected(runtime), ["photos", "other", "stickers", "avatars", "misc"], "Other's checkbox toggles the group")
        try tapCheckbox(runtime, "photos")
        XCTAssertEqual(unselected(runtime), ["other", "stickers", "avatars", "misc"])
        XCTAssertEqual(h.calls, [])
        runtime.set("unselected", .list([]))
        let checks = elements(runtime, { $0.style.checkmark.hasPrefix("icon.settingsCheckboxSelected:") })
        XCTAssertEqual(checks.map { $0.style.image }, Array(repeating: "icon.settingsCheckboxUnselected", count: 5))
        XCTAssertEqual(checks.map { $0.style.value }, [1, 1, 1, 1, 1])
        try tapCheckbox(runtime, "videos")
        XCTAssertEqual(elements(runtime, { $0.style.checkmark == self.checkboxImage("videos") }).first?.style.value, 0)
    }

    func testToggleMaths() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h, revealed: true)
        try tapCheckbox(runtime, "stickers")
        XCTAssertEqual(unselected(runtime), ["stickers", "other"], "a grouped category deselects Other")
        try tapCheckbox(runtime, "avatars")
        XCTAssertEqual(unselected(runtime), ["stickers", "other", "avatars"])
        try tapCheckbox(runtime, "stickers")
        XCTAssertEqual(unselected(runtime), ["other", "avatars"], "Other stays deselected while a grouped category is")
        try tapCheckbox(runtime, "avatars")
        XCTAssertEqual(unselected(runtime), [], "Other is selected again with its last grouped category")
        try tapCheckbox(runtime, "other")
        XCTAssertEqual(unselected(runtime), ["other", "stickers", "avatars", "misc"])
        try tapCheckbox(runtime, "other")
        XCTAssertEqual(unselected(runtime), [])
        h.push?(Self.data([("photos", 10), ("videos", 20), ("files", 30)]))
        try tapCheckbox(runtime, "photos")
        XCTAssertEqual(unselected(runtime), ["photos"], "without an Other group categories toggle alone")
    }

    func testClearButton() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h)
        XCTAssertEqual(texts(element(runtime, "clear")), ["StorageUsage.Clear.Confirm.OK.All"])
        XCTAssertTrue(allTexts(runtime).contains("4997 B selected"))
        runtime.set("unselected", Self.list(["videos"]))
        XCTAssertEqual(texts(element(runtime, "clear")), ["StorageUsage.Selected.ClearDisabled"])
        XCTAssertTrue(allTexts(runtime).contains("1587 B selected"))
        runtime.set("unselected", Self.list(["photos", "videos", "files", "music", "other", "stickers", "avatars", "misc"]))
        XCTAssertEqual(texts(element(runtime, "clear")), ["StorageUsage.Selected.ClearDisabled"])
        XCTAssertFalse(allTexts(runtime).contains { $0.hasSuffix(" selected") })
        XCTAssertEqual(element(runtime, "clear")?.style.disabled, true)
        try tap(runtime, "clear")
        XCTAssertEqual(h.calls, [], "a disabled clear button asks nothing")
        XCTAssertTrue(allTexts(runtime).contains("StorageUsage.CategoryText"))
    }

    func testClearAllConfirmation() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h)
        try tap(runtime, "clear")
        XCTAssertEqual(h.calls, ["confirm clearAllConfirmed nil StorageUsage.Clear.Confirm.Info StorageUsage.Clear.Confirm.OK.All"])
        XCTAssertTrue(runtime.handle("clearAllConfirmed"))
        XCTAssertEqual(h.calls.dropFirst(), ["clearAll [photos,videos,files,music,stickers,avatars,misc] true", "toast 4997 B freed on your Device!"])

        h.calls = []
        runtime.set("unselected", Self.list(["other", "stickers", "avatars", "misc"]))
        try tap(runtime, "clear")
        XCTAssertEqual(h.calls, ["confirm clearAllConfirmed nil StorageUsage.Clear.Confirm.Info StorageUsage.Clear.Confirm.OK.Part"])
        runtime.set("unselected", Self.list(["photos"]))
        XCTAssertTrue(runtime.handle("clearAllConfirmed"))
        XCTAssertEqual(h.calls.dropFirst(), ["clearAll [photos,videos,files,music] false", "toast 4981 B freed on your Device!"], "categories and size are taken when the button is clicked")
        XCTAssertEqual(unselected(runtime), [], "every category is selected again")

        h.calls = []
        runtime.set("unselected", Self.list(["other"]))
        try tap(runtime, "clear")
        XCTAssertEqual(h.calls.last, "confirm clearAllConfirmed nil StorageUsage.Clear.Confirm.Info StorageUsage.Clear.Confirm.OK.All", "Other alone deselected still clears everything")
    }

    func testRefreshedAfterClearing() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h)
        XCTAssertTrue(runtime.handle("refreshed", [.bool(false)]))
        XCTAssertTrue(runtime.handle("refreshed", [.bool(true)]))
        XCTAssertEqual(h.calls, ["scrollTop"])
        h.calls = []
        h.push?(Self.data([("photos", 300)], peer: "42", title: "Alice", allTotal: 4000))
        XCTAssertTrue(runtime.handle("refreshed", [.bool(false)]))
        XCTAssertTrue(runtime.handle("refreshed", [.bool(true)]))
        XCTAssertEqual(h.calls, ["back"])
    }

    func testTitleBarAndKeys() throws {
        let h = Harness()
        let doc = try document(h)
        XCTAssertEqual(doc.title, "Telegram.StorageUsageController")
        XCTAssertEqual(doc.meta["analytics"], .string("settings.storage_usage"))
        XCTAssertEqual(doc.meta["done"], .string("Navigation.Edit"))
        XCTAssertEqual(doc.meta["doneState"], .string("bar"))
        XCTAssertEqual(doc.meta["heightState"], .string("viewport"))
        h.value = Self.data()
        let runtime = try runtime(h)
        XCTAssertEqual(barTitle(runtime), .string("Navigation.Edit"))
        XCTAssertTrue(runtime.handle("done"))
        h.push?(Self.data(editing: true))
        XCTAssertEqual(barTitle(runtime), .string("Navigation.Done"))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(h.calls, ["setEditing true", "setEditing false"])

        h.calls = []
        h.push?(Self.data(hasMessages: true, hasPeers: false))
        XCTAssertEqual(barTitle(runtime), .string("Navigation.Edit"))
        _ = runtime.handle("key", [.string("return")])
        XCTAssertEqual(h.calls, [], "Return does nothing on the global screen without chats, and doesn't fall through to Done")
        h.push?(Self.data(hasMessages: true, hasPeers: true))
        _ = runtime.handle("key", [.string("return")])
        h.push?(Self.data(editing: true, hasMessages: true, hasPeers: true))
        _ = runtime.handle("key", [.string("return")])
        XCTAssertEqual(h.calls, ["setEditing true", "setEditing false"])

        h.calls = []
        h.push?(Self.data(peer: "42", hasMessages: true))
        _ = runtime.handle("key", [.string("return")])
        XCTAssertEqual(h.calls, ["setEditing true"], "one chat's screen needs only its files")
        h.push?(Self.data(peer: "42"))
        _ = runtime.handle("key", [.string("return")])
        XCTAssertEqual(h.calls, ["setEditing true"])

        h.calls = []
        _ = runtime.handle("key", [.string("escape")])
        h.push?(Self.data(editing: true))
        _ = runtime.handle("key", [.string("escape")])
        _ = runtime.handle("key", [.string("up")])
        XCTAssertEqual(h.calls, ["pass", "setEditing false", "pass"], "Escape leaves editing, otherwise goes back")
    }

    func testSelectPanel() throws {
        let h = Harness()
        h.value = Self.data(editing: true)
        let runtime = try runtime(h)
        XCTAssertNil(element(runtime, "selectPanel"), "no panel while nothing is selected")
        h.push?(Self.data(editing: true, selecting: true, selectedBytes: 1500))
        let panel = try XCTUnwrap(element(runtime, "selectPanel"))
        XCTAssertTrue(panel.style.aboveNatives, "the panel draws above the native Chats/Media block")
        XCTAssertEqual(panel.children.first?.style.text, "Clear Selected 1500 B")
        XCTAssertEqual(panel.style.accessibilityLabel, "Clear Selected 1500 B")
        XCTAssertFalse(panel.style.disabled)
        XCTAssertEqual(panel.style.height, 40)
        XCTAssertEqual(panel.style.margin?.top, 10)
        XCTAssertEqual(panel.style.margin?.leading, 20)
        h.push?(Self.data(editing: true, selecting: true, selectedBytes: 0))
        let disabled = try XCTUnwrap(element(runtime, "selectPanel"))
        XCTAssertEqual(disabled.children.first?.style.text, "StorageUsage.Selected.ClearDisabled")
        XCTAssertTrue(disabled.style.disabled)
        runtime.perform(action: try XCTUnwrap(disabled.style.onTap), on: disabled)
        XCTAssertEqual(h.calls, [], "a disabled panel asks nothing")
        h.push?(Self.data(editing: true, selecting: true, selectedBytes: -1))
        XCTAssertEqual(element(runtime, "selectPanel")?.children.first?.style.text, "")
        XCTAssertEqual(element(runtime, "selectPanel")?.style.disabled, true)
        h.push?(Self.data(editing: true, selecting: true, selectedBytes: 2000))
        let current = try XCTUnwrap(element(runtime, "selectPanel"))
        runtime.perform(action: try XCTUnwrap(current.style.onTap), on: current)
        XCTAssertEqual(h.calls, ["confirm clearSelectedConfirmed nil StorageUsage.Clear.Confirm.Info StorageUsage.Clear.Confirm.OK.Part"])
        h.push?(Self.data(editing: true, selecting: true, selectedBytes: 999))
        XCTAssertTrue(runtime.handle("clearSelectedConfirmed"))
        XCTAssertEqual(h.calls.dropFirst(), ["clearSelected", "toast 2000 B freed on your Device!"], "the size is taken when the panel is clicked")
        h.push?(Self.data())
        XCTAssertNil(element(runtime, "selectPanel"))
    }

    func testClearedState() throws {
        let h = Harness()
        h.value = Self.data(cleared: true)
        let runtime = try runtime(h)
        XCTAssertNotNil(element(runtime, "cleared"))
        XCTAssertTrue(pie(runtime).isEmpty)
        XCTAssertNil(element(runtime, "clear"))
        XCTAssertTrue(allTexts(runtime).contains("StorageUsage.Cleared"))
        XCTAssertTrue(allTexts(runtime).contains("StorageUsage.Cleared.Info"))
        h.push?(Self.data([], hasStats: true))
        XCTAssertNotNil(element(runtime, "cleared"), "nothing cached")
        h.push?(Self.data([("photos", 10)], peer: "42", hasStats: false))
        XCTAssertNotNil(element(runtime, "cleared"), "the chat has no statistics any more")
        h.push?(Self.data())
        XCTAssertNil(element(runtime, "cleared"))
    }

    func testCacheLimit() throws {
        let h = Harness()
        h.value = Self.data(limit: 16)
        let runtime = try runtime(h)
        let slider = try XCTUnwrap(element(runtime, "limit"))
        XCTAssertEqual(slider.style.value, 1)
        XCTAssertEqual(slider.style.steps, .list([.string("5GB"), .string("16GB"), .string("32GB"), .string("StorageUsage.Limit.NoLimit")]))
        runtime.perform(action: try XCTUnwrap(slider.style.onChange), on: slider, arguments: [.int(3)])
        runtime.perform(action: try XCTUnwrap(slider.style.onChange), on: slider, arguments: [.int(0)])
        XCTAssertEqual(h.calls, ["limit 2147483647", "limit 5"])
        h.push?(Self.data(limit: 7))
        XCTAssertEqual(element(runtime, "limit")?.style.value, 3, "an unknown limit shows as No Limit")
        XCTAssertTrue(allTexts(runtime).contains("StorageUsage.Limit.Header"))
        XCTAssertTrue(allTexts(runtime).contains("StorageUsage.Limit.InfoUpdated"))
    }

    func testKeepMediaMenus() throws {
        let h = Harness()
        h.value = Self.data(keep: ["privateChats": 86400, "groups": 604800, "channels": 2678400], exceptions: ["groups": 3])
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime, prefix: "keep."), ["privateChats", "groups", "channels", "stories"])
        XCTAssertEqual(texts(element(runtime, "keep.privateChats")?.parent), ["StorageUsage.KeepMedia.Private", "1 days"])
        XCTAssertEqual(texts(element(runtime, "keep.groups")?.parent), ["StorageUsage.KeepMedia.Groups", "3 exceptions", "1 weeks"])
        XCTAssertEqual(texts(element(runtime, "keep.channels")?.parent), ["StorageUsage.KeepMedia.Channels", "1 months"])
        XCTAssertEqual(texts(element(runtime, "keep.stories")?.parent), ["StorageUsage.KeepMedia.Stories", "Timer.Never"])
        XCTAssertEqual(elements(runtime, { $0.style.image.hasPrefix("icon.storageUsage.") && !$0.style.image.contains(".check.") }).map { $0.style.image }, ["icon.storageUsage.privateChats", "icon.storageUsage.groups", "icon.storageUsage.channels", "icon.storageUsage.stories"])
        XCTAssertTrue(allTexts(runtime).contains("StorageUsage.KeepMedia.Description1"))

        try tap(runtime, "keep.groups")
        XCTAssertEqual(h.menu?.items.map(\.title), ["1 days", "1 weeks", "1 months", "Timer.Forever", "", "3 exceptions"])
        XCTAssertEqual(h.menu?.items.map(\.icon), ["menu_autodelete_1d", "menu_autodelete_1w", "menu_autodelete_1m", "menu_forever", nil, "menu_report"])
        try h.pick(1)
        try tap(runtime, "keep.groups")
        try h.pick(5)
        try tap(runtime, "keep.privateChats")
        XCTAssertEqual(h.menu?.items.last?.icon, "menu_add")
        try h.pick(3)
        try tap(runtime, "keep.stories")
        XCTAssertEqual(h.menu?.items.map(\.title), ["1 days", "1 weeks", "Timer.Forever"])
        try h.pick(0)
        XCTAssertEqual(h.calls, ["keepMedia groups 604800", "exceptions groups", "keepMedia privateChats 2147483647", "keepMedia stories 86400"])
    }

    func testSegmentsBlock() throws {
        let h = Harness()
        h.value = Self.data()
        let runtime = try runtime(h, viewport: 700)
        XCTAssertNil(element(runtime, "segments"))
        h.push?(Self.data(segments: true))
        let block = try XCTUnwrap(element(runtime, "segments"))
        XCTAssertEqual(block.style.image, "storageUsage:segments")
        XCTAssertEqual(block.style.height, 636)
    }
}
