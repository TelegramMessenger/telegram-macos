import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-478, S-479, GifKeyboardController, the GIFs tab of the chat input picker):
// - saved GIFs come from the CloudRecentGifs list, live; the recommended emoji tabs come from gif_search_emojies matched to the animated emoji pack: testTabsFollowSavedGifsAndRecommendedEmojis
// - the tabs are Recent (only while there are saved GIFs), Trending, then one tab per recommended emoji; the panel starts on Recent and falls back to Trending when there are no saved GIFs: testTabsFollowSavedGifsAndRecommendedEmojis
// - on load the first page of trending is requested (and the current recommended tab, and the search): testFirstLoadRequestsTrending
// - selecting a tab selects it, loads its first page when it isn't cached yet (clearing its completed offsets) and scrolls the grid to the top; the tab strip centres it: testSelectingATabLoadsItOnceAndScrollsToTop
// - reaching the bottom while the panel is visible loads the next page of the search or of the current trending or emoji tab; one request per tab at a time, no completed offset twice, results appended without repeats, no more pages after the last: testPaginationOnlyWhileVisibleWithoutRepeats
// - the search uses the trimmed query; a new query cancels the running search and resets its pages; the first page waits 0.2 s; results of an older query are dropped; an empty query shows the tabs again: testSearchCancelsDelaysAndDropsStaleResults
// - while searching without results the grid shows the loading placeholder, then the empty state with the query: testSearchStatusShowsLoadingThenEmpty
// - clicking a GIF sends it (slow mode shows its tooltip instead, decided by gifPanel.send), then closes the search and the picker: testTapSendsThenClosesSearchAndPicker
// - the context menu (only in the common mode) offers Remove GIF for saved GIFs or Add GIF, Send Without Sound, Schedule Message, Add Caption and Save As: testMenuItemsFollowSavedStateAndMode
// - Remove GIF removes it and shows "GIF Removed"; Add GIF shows the limit notice (non-Premium at the limit) or "GIF Saved" and always saves it: testMenuActions
// - Send Without Sound / Schedule Message send with those flags; Add Caption opens the media sender, then closes the search and the picker; Save As saves the file: testMenuActions
// - results without a GIF file can't be sent, saved or dragged (legacy sendResult ignores them; sendInlineResult is unreachable because the panel's results never carry a collection): testResultsWithoutFileAreInert
// - holding a GIF shows its preview; dragging it drags the file to the chat: testLongPressPreviewsAndDragForwards
// - the banSendGifs permission text covers the panel; it is read again on appear and when the chat interaction changes: testRestrictionOverlayAndRefresh
// - the release timer hears the panel's and the picker's appear and disappear and the prepare call: testLifecycleEventsReachTheReleaseTimer
// - after 5 minutes hidden the data is released (requests cancelled, pages dropped, the saved list emptied, the tab and the search query kept); when shown or prepared it loads again: testReleaseAndRebuild
// - when the panel disappears only the current tab's pages are kept: testDisappearKeepsOnlyTheCurrentTab
// - Cmd+F toggles the search; tapping the GIFs tab again closes the search and scrolls to the top: testToggleSearchAndScrollup
// - the 56 pt bottom inset of the picker, the tab border hidden under the menu panel: testInsetsAndMenuPanel
// - the sources stop with the screen: testSourcesStopWithTheScreen
// - the search field is focused only through Cmd+F (toggleSearch), never when the panel opens: testSearchIsNotFocusedOnOpen
// - the panel renders its rows in a lazy List and its tab strip in a horizontal ScrollView with inline animated emoji Media: testLazyListAndHorizontalTabsStructure
// - scrolling collapses and fades the search band while browsing, and pins it at the top while searching: testScrollOffsetFadesAndCollapsesSearchBand
// - pagination loads next pages on emoji tabs when visible and never paginates the Recent tab: testEmojiTabPaginationAndRecentTabNoPagination

final class GifPanelFlowTests: XCTestCase {
    func testTabsFollowSavedGifsAndRecommendedEmojis() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.value("tab"), .string("recent"))
        flow.publishSaved([])
        flow.publishEmojis()
        XCTAssertEqual(flow.value("tab"), .string("trending"))
        XCTAssertNil(flow.find("tab.recent"))
        XCTAssertNotNil(flow.find("tab.trending"))
        XCTAssertNotNil(flow.find("tab.emoji.1"))
        XCTAssertEqual(flow.find("tab.emoji.1")?.style.accessibilityLabel, "😂")
        flow.publishSaved(["s1", "s2"])
        XCTAssertNotNil(flow.find("tab.recent"))
        XCTAssertEqual(flow.value("tab"), .string("trending"))
        try flow.tap("tab.recent")
        XCTAssertNotNil(flow.find("s1"))
        XCTAssertNotNil(flow.find("s2"))
        XCTAssertEqual(flow.stub.savedLive, [true])
    }

    func testFirstLoadRequestsTrending() throws {
        let flow = try Flow()
        flow.appear()
        XCTAssertEqual(flow.stub.searches.map(\.description), ["trending|||false"])
    }

    func testSelectingATabLoadsItOnceAndScrollsToTop() throws {
        let flow = try Flow()
        flow.publishSaved(["s1"])
        flow.publishEmojis()
        flow.appear()
        try flow.tap("tab.emoji.1")
        XCTAssertEqual(flow.value("tab"), .string("emoji.1"))
        XCTAssertEqual(flow.stub.searches.map(\.description), ["trending|||false", "emoji.1|😂||false"])
        XCTAssertEqual(flow.stub.calls.filter { $0 == "scrollToTop" }.count, 1)
        flow.reply(1, ["e1"], next: "")
        XCTAssertNotNil(flow.find("e1"))
        try flow.tap("tab.trending")
        try flow.tap("tab.emoji.1")
        XCTAssertEqual(flow.stub.searches.count, 2)
        XCTAssertEqual(flow.stub.calls.filter { $0 == "scrollToTop" }.count, 3)
        XCTAssertNotNil(flow.find("e1"))
        try flow.tap("tab.recent")
        XCTAssertEqual(flow.stub.searches.count, 2)
        XCTAssertNotNil(flow.find("s1"))
    }

    func testPaginationOnlyWhileVisibleWithoutRepeats() throws {
        let flow = try Flow()
        flow.publishSaved([])
        flow.appear()
        flow.reply(0, ["t1", "t2"], next: "20")
        XCTAssertNotNil(flow.find("t2"))
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.stub.searches.count, 1)
        flow.handle("willAppear")
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.stub.searches.last?.description, "trending||20|false")
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.stub.searches.count, 2)
        flow.reply(1, ["t2", "t3"], next: "40")
        XCTAssertNotNil(flow.find("t3"))
        XCTAssertEqual(flow.rowIds(), ["t1", "t2", "t3"])
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.stub.searches.last?.description, "trending||40|false")
        flow.reply(2, ["t4"], next: "20")
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.stub.searches.count, 3)
        XCTAssertEqual(flow.rowIds(), ["t1", "t2", "t3", "t4"])
    }

    func testSearchCancelsDelaysAndDropsStaleResults() throws {
        let flow = try Flow()
        flow.publishSaved(["s1"])
        flow.appear()
        flow.reply(0, ["t1"], next: "")
        flow.query("  cats ")
        XCTAssertEqual(flow.stub.calls.last, "cancel search")
        XCTAssertEqual(flow.stub.searches.last?.description, "search|cats||true")
        XCTAssertEqual(flow.find("tabs")?.style.margin?.top ?? 0, -46)
        flow.query("dogs")
        XCTAssertEqual(flow.stub.searches.last?.description, "search|dogs||true")
        flow.reply(1, ["c1"], next: "")
        XCTAssertNil(flow.find("c1"))
        flow.reply(2, ["d1"], next: "10")
        XCTAssertNotNil(flow.find("d1"))
        XCTAssertNil(flow.find("s1"))
        flow.handle("willAppear")
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.stub.searches.last?.description, "search|dogs|10|false")
        flow.query("")
        XCTAssertEqual(flow.value("search"), .null)
        XCTAssertEqual(flow.find("tabs")?.style.margin?.top ?? 0, 0)
        XCTAssertNotNil(flow.find("s1"))
        XCTAssertEqual(flow.stub.calls.filter { $0 == "cancel search" }.count, 3)
    }

    func testSearchStatusShowsLoadingThenEmpty() throws {
        let flow = try Flow()
        flow.appear()
        flow.query("zzz")
        XCTAssertNotNil(flow.find("searchLoading"))
        flow.reply(1, [], next: "")
        XCTAssertNil(flow.find("searchLoading"))
        XCTAssertNotNil(flow.find("searchEmpty"))
        var texts: [String] = []
        flow.runtime.root.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
        XCTAssertTrue(texts.contains("RequestJoin.List.SearchEmpty.Header"))
        XCTAssertTrue(texts.contains("RequestJoin.List.SearchEmpty"))
    }

    func testTapSendsThenClosesSearchAndPicker() throws {
        let flow = try Flow()
        flow.appear()
        flow.query("cats")
        flow.reply(1, ["c1"], next: "")
        flow.stub.sendResult = false
        try flow.tap("c1")
        XCTAssertEqual(flow.stub.calls.last, "send c1 false false")
        XCTAssertFalse(flow.stub.calls.contains("close"))
        XCTAssertNotEqual(flow.value("search"), .null)
        flow.stub.sendResult = true
        try flow.tap("c1")
        XCTAssertEqual(Array(flow.stub.calls.suffix(3)), ["send c1 false false", "cancel search", "close"])
        XCTAssertEqual(flow.value("search"), .null)
        XCTAssertEqual(flow.value("query"), .string(""))
    }

    func testMenuItemsFollowSavedStateAndMode() throws {
        let flow = try Flow()
        flow.publishSaved(["s1"])
        flow.appear()
        flow.reply(0, ["t1"], next: "")
        try flow.menu("s1")
        XCTAssertEqual(flow.stub.menu.map(\.reply), ["remove", "silent", "schedule", "caption", "saveAs"].map(Value.string))
        XCTAssertEqual(flow.stub.menu.map(\.title), ["Message.Context.RemoveGif", "Chat.Send.WithoutSound", "Chat.Send.ScheduledMessage", "Gif.Keyboard.AddCaption", "Chat.Context.SaveMedia"])
        XCTAssertEqual(flow.stub.menu.map(\.icon), ["menu_remove_gif", "menu_mute", "menu_schedule_message", "menu_bio", "menu_save_as"])
        try flow.tap("tab.trending")
        try flow.menu("t1")
        XCTAssertEqual(flow.stub.menu.first?.reply, .string("save"))
        XCTAssertEqual(flow.stub.menu.first?.icon, "menu_add_gif")
        let menus = flow.stub.menuCount
        flow.runtime.set("mode", .string("selectAvatar"))
        _ = flow.runtime.flush()
        try flow.menu("t1")
        XCTAssertEqual(flow.stub.menuCount, menus)
    }

    func testMenuActions() throws {
        let flow = try Flow()
        flow.publishSaved(["s1"], limit: 1)
        flow.appear()
        flow.reply(0, ["t1"], next: "")
        try flow.menu("s1")
        XCTAssertEqual(flow.stub.pinnedID, "s1")
        flow.pick("remove")
        XCTAssertEqual(flow.stub.pinnedID, "")
        XCTAssertEqual(Array(flow.stub.calls.suffix(2)), ["remove s1", "toast Chat.Context.Gif.Removed"])
        try flow.tap("tab.trending")
        try flow.menu("t1")
        flow.pick("save")
        XCTAssertEqual(Array(flow.stub.calls.suffix(2)), ["limitNotice", "save t1"])
        flow.publishSaved(["s1"], limit: 2)
        try flow.menu("t1")
        flow.pick("save")
        XCTAssertEqual(Array(flow.stub.calls.suffix(2)), ["toast Chat.Context.Gif.Added", "save t1"])
        flow.publishSaved(["s1"], limit: 1)
        flow.stub.premium?(.bool(true))
        _ = flow.runtime.flush()
        try flow.menu("t1")
        flow.pick("save")
        XCTAssertEqual(Array(flow.stub.calls.suffix(2)), ["toast Chat.Context.Gif.Added", "save t1"])
        flow.stub.sendResult = false
        try flow.menu("t1")
        flow.pick("silent")
        XCTAssertEqual(flow.stub.calls.last, "send t1 true false")
        try flow.menu("t1")
        flow.pick("schedule")
        XCTAssertEqual(flow.stub.calls.last, "send t1 false true")
        try flow.menu("t1")
        flow.pick("saveAs")
        XCTAssertEqual(flow.stub.calls.last, "saveAs t1")
        flow.query("x")
        flow.reply(1, ["t1"], next: "")
        try flow.menu("t1")
        flow.pick("caption")
        XCTAssertEqual(Array(flow.stub.calls.suffix(3)), ["caption t1", "cancel search", "close"])
        XCTAssertEqual(flow.value("search"), .null)
    }

    func testResultsWithoutFileAreInert() throws {
        let flow = try Flow()
        flow.publishSaved([])
        flow.appear()
        flow.reply(0, ["x1"], next: "", file: false)
        let calls = flow.stub.calls
        try flow.tap("x1")
        try flow.menu("x1")
        try flow.drag("x1", ended: true)
        XCTAssertEqual(flow.stub.calls, calls)
        XCTAssertEqual(flow.stub.menuCount, 0)
    }

    func testLongPressPreviewsAndDragForwards() throws {
        let flow = try Flow()
        flow.publishSaved(["s1"])
        let cell = try XCTUnwrap(flow.find("s1"))
        XCTAssertEqual(cell.style.image, "gif:s1")
        XCTAssertEqual(cell.style.accessibilityLabel, "Chat.List.GIF")
        flow.runtime.perform(action: try XCTUnwrap(cell.style.onLongPress), on: cell)
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.stub.calls.last, "peek")
        try flow.drag("s1", ended: false)
        XCTAssertEqual(flow.stub.calls.last, "drag s1 false")
        try flow.drag("s1", ended: true)
        XCTAssertEqual(flow.stub.calls.last, "drag s1 true")
    }

    func testRestrictionOverlayAndRefresh() throws {
        let flow = try Flow()
        XCTAssertNil(flow.find("restriction"))
        XCTAssertNotNil(flow.find("grid"))
        XCTAssertEqual(flow.stub.restrictionRevisions, [0])
        flow.stub.restriction?(.string("Banned"))
        _ = flow.runtime.flush()
        let overlay = try XCTUnwrap(flow.find("restriction"))
        var text = ""
        overlay.forEachDescendant { if $0.kind == .text { text = $0.style.text } }
        XCTAssertEqual(text, "Banned")
        XCTAssertNotNil(overlay.style.onTap)
        XCTAssertNil(flow.find("grid"))
        XCTAssertNil(flow.find("search"))
        flow.handle("willAppear")
        flow.handle("chatUpdated")
        XCTAssertEqual(flow.stub.restrictionRevisions, [0, 1, 2])
    }

    func testLifecycleEventsReachTheReleaseTimer() throws {
        let flow = try Flow()
        for event in ["willAppear", "willDisappear", "hostWillAppear", "hostWillDisappear", "prepare"] {
            flow.handle(event)
        }
        XCTAssertEqual(flow.stub.calls.filter { $0.hasPrefix("visibility") }, ["visibility willAppear", "visibility willDisappear", "visibility hostWillAppear", "visibility hostWillDisappear", "visibility prepare"])
        XCTAssertEqual(flow.value("visible"), .bool(false))
    }

    func testReleaseAndRebuild() throws {
        let flow = try Flow()
        flow.publishSaved(["s1"])
        flow.appear()
        flow.reply(0, ["t1"], next: "20")
        flow.query("cats")
        flow.reply(1, ["c1"], next: "")
        flow.stub.released?(.bool(true))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.value("live"), .bool(false))
        XCTAssertEqual(flow.value("tab"), .string("recent"))
        XCTAssertEqual(flow.stub.calls.last, "cancel ")
        XCTAssertEqual(flow.stub.savedLive, [true, false])
        XCTAssertNil(flow.find("c1"))
        XCTAssertEqual(flow.value("feeds"), .record([:]))
        let search = try XCTUnwrap(flow.value("search")?.asRecord)
        XCTAssertEqual(search["query"], .string("cats"))
        XCTAssertEqual(search["items"], .list([]))
        flow.stub.released?(.bool(false))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.value("live"), .bool(true))
        XCTAssertEqual(flow.stub.savedLive, [true, false, true])
        flow.query("")
        flow.publishSaved(["s1"])
        XCTAssertEqual(flow.value("tab"), .string("recent"))
        XCTAssertNotNil(flow.find("s1"))
        XCTAssertEqual(Array(flow.stub.searches.suffix(2).map(\.description)), ["trending|||false", "search|cats||true"])
    }

    func testDisappearKeepsOnlyTheCurrentTab() throws {
        let flow = try Flow()
        flow.publishSaved([])
        flow.publishEmojis()
        flow.appear()
        flow.reply(0, ["t1"], next: "")
        try flow.tap("tab.emoji.1")
        flow.reply(1, ["e1"], next: "")
        flow.handle("disappear")
        XCTAssertEqual(flow.stub.keptTab, "emoji.1")
        XCTAssertEqual(flow.value("feeds")?.asRecord?["trending"] ?? .null, .null)
        XCTAssertNotEqual(flow.value("feeds")?.asRecord?["emoji.1"] ?? .null, .null)
        try flow.tap("tab.trending")
        XCTAssertEqual(flow.stub.searches.last?.description, "trending|||false")
    }

    func testToggleSearchAndScrollup() throws {
        let flow = try Flow()
        flow.handle("toggleSearch")
        XCTAssertEqual(flow.stub.calls.last, "focus search")
        flow.query("cats")
        flow.handle("toggleSearch")
        XCTAssertEqual(flow.value("search"), .null)
        flow.query("dogs")
        flow.handle("scrollup")
        XCTAssertEqual(flow.value("search"), .null)
        XCTAssertEqual(flow.stub.calls.last, "scrollToTop")
    }

    func testInsetsAndMenuPanel() throws {
        let flow = try Flow(state: ["bottomInset": .int(56), "menuPanel": .bool(false)])
        let grid = try XCTUnwrap(flow.find("grid"))
        var heights: [Double] = []
        for child in grid.children where child.kind == .spacer { heights.append(child.style.height ?? 0) }
        XCTAssertEqual(heights, [46, 102])
        var tabBorder = 0
        flow.find("tabs")?.forEachDescendant { if $0.kind == .rect && $0.style.height == 1 { tabBorder += 1 } }
        XCTAssertEqual(tabBorder, 1)
        flow.runtime.set("menuPanel", .bool(true))
        _ = flow.runtime.flush()
        tabBorder = 0
        flow.find("tabs")?.forEachDescendant { if $0.kind == .rect && $0.style.height == 1 { tabBorder += 1 } }
        XCTAssertEqual(tabBorder, 0)
    }

    func testSearchIsNotFocusedOnOpen() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.runtime.document.meta["autoFocus"], .bool(false))
        flow.appear()
        flow.handle("willAppear")
        XCTAssertFalse(flow.stub.calls.contains("focus search"))
        flow.handle("toggleSearch")
        XCTAssertEqual(flow.stub.calls.last, "focus search")
    }

    func testSourcesStopWithTheScreen() throws {
        var stopped = 0
        var flow: Flow? = try Flow(onStop: { stopped += 1 })
        XCTAssertNotNil(flow?.runtime)
        flow?.runtime.stopSources()
        flow = nil
        XCTAssertGreaterThanOrEqual(stopped, 2)
    }

    func testLazyListAndHorizontalTabsStructure() throws {
        let flow = try Flow()
        flow.publishSaved(["s1"])
        flow.publishEmojis()
        var hasHorizontalTabs = false
        var hasLazyList = false
        var inlineMedia: [String] = []
        flow.runtime.root.forEachDescendant { element in
            if element.kind == .hscroll { hasHorizontalTabs = true }
            if element.kind == .list { hasLazyList = true }
            if element.kind == .media { inlineMedia.append(element.style.image) }
        }
        XCTAssertTrue(hasHorizontalTabs)
        XCTAssertTrue(hasLazyList)
        XCTAssertTrue(inlineMedia.contains("gif:s1"))
        XCTAssertTrue(inlineMedia.contains("sticker:1:inline"))
    }

    func testScrollOffsetFadesAndCollapsesSearchBand() throws {
        let flow = try Flow()
        flow.publishSaved(["s1"])
        XCTAssertEqual(flow.find("searchBand")?.style.margin?.top ?? -1, 46)
        XCTAssertEqual(flow.find("searchBand")?.style.opacity ?? -1, 1, accuracy: 0.001)
        flow.runtime.set("offset", .double(23))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.find("searchBand")?.style.margin?.top ?? -1, 23)
        XCTAssertEqual(flow.find("searchBand")?.style.opacity ?? -1, 0.5, accuracy: 0.001)
        flow.runtime.set("offset", .double(46))
        _ = flow.runtime.flush()
        XCTAssertEqual(try XCTUnwrap(flow.find("searchBand")).style.margin?.top ?? 0, 0)
        XCTAssertEqual(flow.find("searchBand")?.style.opacity ?? -1, 0, accuracy: 0.001)
        flow.query("cats")
        XCTAssertEqual(try XCTUnwrap(flow.find("searchBand")).style.margin?.top ?? 0, 0)
        XCTAssertEqual(flow.find("searchBand")?.style.opacity ?? -1, 1, accuracy: 0.001)
    }

    func testEmojiTabPaginationAndRecentTabNoPagination() throws {
        let flow = try Flow()
        flow.publishSaved(["s1"])
        flow.publishEmojis()
        flow.appear()
        flow.handle("willAppear")
        let initialSearches = flow.stub.searches.count
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.stub.searches.count, initialSearches)
        try flow.tap("tab.emoji.1")
        flow.reply(1, ["e1"], next: "page2")
        flow.handle("scrollEnd")
        XCTAssertEqual(flow.stub.searches.last?.description, "emoji.1|😂|page2|false")
        flow.reply(2, ["e2"], next: "")
        XCTAssertEqual(flow.rowIds(), ["e1", "e2"])
    }

    private struct Search: CustomStringConvertible {
        let key: String
        let query: String
        let offset: String
        let generation: Value
        let delayed: Bool
        var description: String { "\(key)|\(query)|\(offset)|\(delayed)" }
    }

    private final class Stub {
        var calls: [String] = []
        var pinnedID: String?
        var keptTab: String?
        var searches: [Search] = []
        var replies: [(Value) -> Void] = []
        var saved: ((Value) -> Void)?
        var savedLive: [Bool] = []
        var emojis: ((Value) -> Void)?
        var restriction: ((Value) -> Void)?
        var restrictionRevisions: [Int] = []
        var released: ((Value) -> Void)?
        var premium: ((Value) -> Void)?
        var menu: [LoomMenuItem] = []
        var menuCount = 0
        var menuReply: ((Value) -> Void)?
        var sendResult = true
        var pendingNext = ""
    }

    private final class Flow {
        let runtime: LoomRuntime
        let stub = Stub()

        init(state: [String: Value] = [:], onStop: @escaping () -> Void = {}) throws {
            let stub = self.stub
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("gifPanel.saved") { args, _, update in
                stub.savedLive.append(args[0].isTruthy)
                if args[0].isTruthy {
                    stub.saved = update
                } else {
                    update(.record(["items": .list([]), "limit": .int(0), "premiumLimit": .int(0)]))
                }
                return onStop
            }
            libraries.implementSource("gifPanel.emojis") { args, _, update in
                if args[0].isTruthy { stub.emojis = update }
                return {}
            }
            libraries.implementSource("gifPanel.restriction") { args, _, update in
                stub.restrictionRevisions.append(args[0].asInt ?? -1)
                stub.restriction = update
                update(.string(""))
                return {}
            }
            libraries.implementSource("gifPanel.released") { _, _, update in
                stub.released = update
                return onStop
            }
            libraries.implementSource("account.isPremium") { _, _, update in
                stub.premium = update
                update(.bool(false))
                return {}
            }
            libraries.implementAction("gifPanel.visibility") { args, _ in stub.calls.append("visibility \(args[0].text)") }
            libraries.implementAction("gifPanel.search") { args, call in
                stub.searches.append(Search(key: args[1].text, query: args[2].text, offset: args[3].text, generation: args[4], delayed: args[5].isTruthy))
                stub.replies.append { items in call.send(args[0].text, [args[1], args[2], args[3], args[4], items, .string(stub.pendingNext)]) }
            }
            libraries.implementAction("gifPanel.cancel") { args, _ in stub.calls.append("cancel \(args[0].text)") }
            libraries.implementAction("gifPanel.keepTab") { args, _ in stub.keptTab = args[0].text }
            libraries.implementAction("gifPanel.pinMenu") { args, _ in stub.pinnedID = args[0].text }
            libraries.implement("gifPanel.rows") { args in
                .list((args[0].asList ?? []).map { item in
                    let id = item.asRecord?["id"]?.text ?? ""
                    return .record(["id": .string(id), "height": .int(100), "total": .int(350), "cells": .list([
                        .record(["id": .string(id), "media": .string("gif:" + id), "x": .int(0), "width": .int(350), "file": item.asRecord?["file"] ?? .bool(true)]),
                    ])])
                })
            }
            libraries.implementAction("gifPanel.send") { args, call in
                stub.calls.append("send \(args[1].text) \(args[2].isTruthy) \(args[3].isTruthy)")
                call.send(args[0].text, [.bool(stub.sendResult)])
            }
            libraries.implementAction("gifPanel.close") { _, _ in stub.calls.append("close") }
            libraries.implementAction("gifPanel.caption") { args, call in
                stub.calls.append("caption \(args[1].text)")
                call.send(args[0].text, [])
            }
            libraries.implementAction("gifPanel.save") { args, _ in stub.calls.append("save \(args[0].text)") }
            libraries.implementAction("gifPanel.remove") { args, _ in stub.calls.append("remove \(args[0].text)") }
            libraries.implementAction("gifPanel.limitNotice") { _, _ in stub.calls.append("limitNotice") }
            libraries.implementAction("gifPanel.saveAs") { args, _ in stub.calls.append("saveAs \(args[0].text)") }
            libraries.implementAction("gifPanel.peek") { _, _ in stub.calls.append("peek") }
            libraries.implementAction("gifPanel.drag") { args, _ in stub.calls.append("drag \(args[0].text) \(args[1].isTruthy)") }
            libraries.implementAction("gifPanel.scrollToTop") { _, _ in stub.calls.append("scrollToTop") }
            libraries.implementAction("ui.toast") { args, _ in stub.calls.append("toast \(args[0].text)") }
            libraries.implementAction("ui.focus") { args, _ in stub.calls.append("focus \(args[0].text)") }
            libraries.implementAction("ui.menu") { args, call in
                stub.menu = LoomMenuItem.parse(args[1])
                stub.menuCount += 1
                stub.menuReply = { call.send(args[0].text, [$0]) }
            }
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.gifs.loom")
            let document = try LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: try Document(data: document.encoded()), lazy: false, libraries: libraries, trust: .app)
            for (name, value) in state { runtime.set(name, value) }
            runtime.activateSources()
            _ = runtime.flush()
        }

        func value(_ name: String) -> Value? {
            _ = runtime.flush()
            return runtime.value(of: name)
        }

        func find(_ id: String) -> Element? {
            _ = runtime.flush()
            var found: Element?
            runtime.root.forEachDescendant { element in
                if found == nil, element.style.id == id { found = element }
            }
            return found
        }

        func drain() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            _ = runtime.flush()
        }

        func rowIds() -> [String] {
            _ = runtime.flush()
            var ids: [String] = []
            runtime.root.forEachDescendant { element in
                if element.kind == .media, element.style.image.hasPrefix("gif:") { ids.append(String(element.style.image.dropFirst(4))) }
            }
            return ids
        }

        func handle(_ name: String, _ arguments: [Value] = []) {
            _ = runtime.handle(name, arguments)
            drain()
        }

        func appear() { handle("appear") }

        func query(_ text: String) {
            runtime.set("query", .string(text))
            handle("queryChanged", [.string(text)])
        }

        func publishSaved(_ ids: [String], limit: Int = 200) {
            stub.saved?(.record(["items": .list(ids.map { .record(["id": .string($0), "file": .bool(true)]) }), "limit": .int(limit), "premiumLimit": .int(400)]))
            _ = runtime.flush()
        }

        func publishEmojis() {
            stub.emojis?(.list([.record(["id": .string("emoji.1"), "media": .string("sticker:1"), "query": .string("😂"), "label": .string("😂")])]))
            _ = runtime.flush()
        }

        func reply(_ index: Int, _ ids: [String], next: String, file: Bool = true) {
            stub.pendingNext = next
            stub.replies[index](.list(ids.map { .record(["id": .string($0), "file": .bool(file)]) }))
            drain()
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
            drain()
        }

        func menu(_ id: String) throws {
            let element = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onMenu, id), on: element)
            drain()
        }

        func drag(_ id: String, ended: Bool) throws {
            let element = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onDrag, id), on: element, arguments: [.double(10), .double(10), .bool(ended)])
            drain()
        }

        func pick(_ id: String) {
            guard let item = stub.menu.first(where: { $0.reply == .string(id) }) else {
                XCTFail("no menu item \(id)")
                return
            }
            stub.menuReply?(item.reply)
            drain()
        }
    }
}

private extension Value {
    var asRecord: [String: Value]? {
        if case let .record(r) = self { return r.dictionary }
        return nil
    }
}
