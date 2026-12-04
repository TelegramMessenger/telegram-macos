import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-475, S-476, S-477, NStickersViewController and StickerPackPanelRowItem, the Stickers tab of the chat input picker and the standalone sticker pickers):
// - the grid shows favourites, recent, the group's pack and every installed pack (built by stickerPanel.packs: dedup, premium filter, premium last, 20 recent); each section gets a header row and lines of stickers: testSectionsAndTabs
// - the tabs are Trending (common mode, featured packs present or loading, with the unread icon), Favorites, Recent, the group pack and one tab per installed pack: testSectionsAndTabs, testFeaturedTabOnlyInCommonMode
// - clicking a pack tab selects it and scrolls its section to the top; scrolling the grid selects the section at the top (stickerPanel.topSection) and the strip reveals it; the Trending tab toggles the search: testTabsScrollTheGridAndFollowIt
// - installed pack tabs reorder by dragging; the pack moves next to the target pack, after it when moved forward: testReorderPacks
// - the pack tab menu offers Remove, which archives the pack (no menu on the other tabs, not gated by mode): testPackTabMenuArchives
// - clicking a sticker sends it with its pack (slow mode, send flight and the pack id are decided by stickerPanel.send); a Premium sticker without Premium opens the Premium preview instead: testTapSendsOrPreviewsPremium
// - in search results, clicking a sticker of a found set or its title opens the pack preview; clicking an installed pack's title opens it too, Recent's does nothing: testFoundPackAndHeaderOpenThePack
// - the sticker menu (common mode only, none for a locked Premium sticker): View Sticker Set (favourites and recent, with a set), Remove from Favorites (installed and favourite) or Add to Favorites (installed or recent), Send Without Sound, Schedule Message (not in chats with paid messages), Remove From Recent (recent) or Remove from Favorites (favourites): testMenuComposition
// - Remove from Favorites shows its notice and removes; Add to Favorites shows the limit notice at the limit without Premium and always adds with the Premium-dependent limit, then "Added" (not at the limit) or the error; Send Without Sound and Schedule Message send with those flags; Remove From Recent removes it: testMenuActions
// - the Recent header's clear button (common mode only) asks to confirm and clears the recent stickers: testClearRecentConfirms
// - the search uses the lowercased trimmed query; a new query cancels the running search and scrolls to the top; stale results are dropped; while searching the tabs slide away; loading, then results or the empty state; an empty query shows the packs again: testSearch
// - the emoji categories search their stickers; the back button leaves the category; the categories hide while typing: testCategories
// - the categories sit in the search pill beside the left-oriented field (legacy SearchView.isLeftOrientated with AnimatedEmojiesCategories: the magnifier and placeholder at the leading edge, the strip takes the rest of the pill (categoryRect: field - holderSize, no count clamp, unlike the emoji panel), from 35 pt while a category is selected), never under the field, and hide while the field is focused; the pill is surface, or clear over the window material in the menu panel: testCategoriesSitBesideTheFieldAndHideWhileItIsFocused
// - found sets show Add (installs, then closes the search and scrolls to the new pack, without the search's scroll to the top) or Added (deletes the pack): testFoundSetAddAndRemove
// - the Create Sticker tile opens the sticker creator: testCreateTile
// - holding a sticker shows its preview; dragging it drags it to the chat unless it is a locked Premium sticker: testLongPressAndDrag
// - the banSendStickers permission text covers the panel and follows the chat: testRestriction
// - the panel's and the picker's appear, disappear and prepare reach the panel (release timer, featured loading, choosing-sticker activity end): testLifecycle
// - after 5 minutes hidden the data is released (sources stop, the search kept loading); when shown again it loads, the search runs again: testReleaseAndRebuild
// - Escape leaves a category or the search, otherwise it passes; Cmd+F toggles the search; tapping the Stickers tab again closes the search and scrolls to the top: testEscapeToggleAndScrollup
// - the picker's bottom inset and the menu panel chrome; opening the panel doesn't take the keyboard focus from the message input (meta autoFocus false); the Emoji/Stickers/GIF section swipe is blocked while the mouse is over the pack tabs or the search field with its categories (meta noSwipe, read by LoomScreenController.supportSwipes): testInsetsAndMenuPanel
// - the sources stop with the screen: testSourcesStopWithTheScreen
// Library-only (Swift, not reachable from this test): the category icons (stickerPanel:g:<id>: the legacy theme icon for a known title, else the category emoji played once and tinted grayIcon at 0.8, as AnimatedEmojiesCategories), the choosing-sticker activity on user scrolls (stickerPanel.topSection), the scroll pin after scrollTo, the scroll position restored after a release (not for search results), slow mode and the send flight, featured set preloading (once per set), the pack order transaction, cell playback only while in a window and not in lite mode, Escape in the standalone pickers (LoomScreenController routes it to on key in a popover).
// Unreachable in legacy and not built: the inline trending row (its entry is commented out), so closeInlineFeatured and openFeatured never run.

final class StickersPanelFlowTests: XCTestCase {
    func testSectionsAndTabs() throws {
        let flow = try Flow()
        flow.publishPacks()
        XCTAssertEqual(flow.tabIds(), ["tab.saved", "tab.recent", "tab.specific", "tab.pack.1_2", "tab.pack.1_3"])
        XCTAssertNotNil(flow.find("h.recent"))
        XCTAssertNotNil(flow.find("cell.recent.11"))
        XCTAssertNotNil(flow.find("cell.pack.1_2.21"))
        XCTAssertEqual(flow.stub.packsLive, [true])
        flow.publishFeatured(show: true, unread: true)
        XCTAssertEqual(flow.tabIds().first, "tab.featured")
        var images: [String] = []
        flow.find("tab.featured")?.forEachDescendant { if $0.kind == .image { images.append($0.style.image) } }
        XCTAssertEqual(images, ["icon.stickerPanelFeaturedUnread"])
    }

    func testStickerOffsetsFollowTheirColumnAndFittedSize() throws {
        let flow = try Flow()
        flow.publishPacks(create: true)
        XCTAssertEqual(flow.find("create.recent")?.style.margin?.leading, 5)
        XCTAssertEqual(flow.find("cell.recent.11")?.style.margin?.leading, 75)
        XCTAssertEqual(flow.find("cell.pack.1_2.22")?.style.margin?.leading, 75)
        XCTAssertEqual(flow.find("cell.pack.1_2.22")?.style.margin?.top, 14)
    }

    func testFeaturedTabOnlyInCommonMode() throws {
        let flow = try Flow(state: ["mode": .string("intro")])
        flow.publishPacks()
        flow.publishFeatured(show: true, unread: false)
        XCTAssertNil(flow.find("tab.featured"))
    }

    func testFeaturedTabReadStateAndLazyGrid() throws {
        let flow = try Flow()
        flow.publishPacks()
        flow.publishFeatured(show: true, unread: false)
        let tab = try XCTUnwrap(flow.find("tab.featured"))
        var images: [String] = []
        tab.forEachDescendant { if $0.kind == .image { images.append($0.style.image) } }
        XCTAssertEqual(images, ["icon.stickerPanelFeatured"])
        var hasHorizontalTabs = false
        var hasLazyGrid = false
        flow.runtime.root.forEachDescendant { element in
            if element.kind == .hscroll { hasHorizontalTabs = true }
            if element.kind == .list { hasLazyGrid = true }
        }
        XCTAssertTrue(hasHorizontalTabs)
        XCTAssertTrue(hasLazyGrid)
        flow.publishFeatured(show: false, unread: false)
        XCTAssertNil(flow.find("tab.featured"))
    }

    func testTabsScrollTheGridAndFollowIt() throws {
        let flow = try Flow()
        flow.publishPacks()
        XCTAssertEqual(flow.value("selected"), .string(""))
        try flow.tap("tab.pack.1_3")
        XCTAssertEqual(flow.value("selected"), .string("pack.1_3"))
        XCTAssertEqual(flow.stub.calls.last, "scrollTo pack.1_3")
        flow.stub.top?(.string("recent"))
        flow.drain()
        XCTAssertEqual(flow.value("selected"), .string("recent"))
        flow.publishFeatured(show: true, unread: false)
        try flow.tap("tab.featured")
        XCTAssertEqual(flow.stub.calls.last, "focus search")
    }

    func testReorderPacks() throws {
        let flow = try Flow()
        flow.publishPacks()
        let moves = try XCTUnwrap(flow.firstMove())
        flow.runtime.perform(action: try XCTUnwrap(moves.style.onMove), on: moves, arguments: [.int(0), .int(1)])
        flow.drain()
        XCTAssertEqual(flow.stub.calls.last, "movePack 1_2 1_3 true")
        flow.handle("movePack", [.int(1), .int(0)])
        XCTAssertEqual(flow.stub.calls.last, "movePack 1_3 1_2 false")
        let count = flow.stub.calls.count
        flow.handle("movePack", [.int(1), .int(1)])
        XCTAssertEqual(flow.stub.calls.count, count)
    }

    func testPackTabMenuArchives() throws {
        let flow = try Flow(state: ["mode": .string("intro")])
        flow.publishPacks()
        try flow.menu("tab.pack.1_2")
        XCTAssertEqual(flow.stub.menu.map { $0.reply }, [.string("remove")])
        flow.pick("remove")
        XCTAssertEqual(flow.stub.calls.last, "archivePack 1_2")
        let menus = flow.stub.menuCount
        try flow.menu("tab.recent")
        XCTAssertEqual(flow.stub.menuCount, menus)
    }

    func testTapSendsOrPreviewsPremium() throws {
        let flow = try Flow()
        flow.publishPacks()
        try flow.tap("cell.pack.1_2.21")
        XCTAssertEqual(flow.stub.calls.last, "send m.pack.21 false false")
        try flow.tap("cell.pack.1_2.22")
        XCTAssertEqual(flow.stub.calls.last, "premiumPreview m.pack.22")
        flow.stub.premium?(.bool(true))
        flow.drain()
        try flow.tap("cell.pack.1_2.22")
        XCTAssertEqual(flow.stub.calls.last, "send m.pack.22 false false")
    }

    func testFoundPackAndHeaderOpenThePack() throws {
        let flow = try Flow()
        flow.publishPacks()
        try flow.tap("title.pack.1_2")
        XCTAssertEqual(flow.stub.calls.last, "showPack 1_2")
        let count = flow.stub.calls.count
        try flow.tap("title.recent")
        XCTAssertEqual(flow.stub.calls.count, count)
        flow.query("cats")
        flow.replySearch(0, sections: [Flow.found(installed: false)])
        try flow.tap("cell.found.1_9.91")
        XCTAssertEqual(flow.stub.calls.last, "showPack 1_9")
        try flow.tap("title.found.1_9")
        XCTAssertEqual(flow.stub.calls.last, "showPack 1_9")
    }

    func testMenuComposition() throws {
        let flow = try Flow()
        flow.publishPacks(savedIds: ["21"])
        try flow.menu("cell.recent.11")
        XCTAssertEqual(flow.menuIds(), ["viewSet", "favorite", "silent", "schedule", "removeRecent"])
        try flow.menu("cell.saved.1")
        XCTAssertEqual(flow.menuIds(), ["viewSet", "silent", "schedule", "unfavorite"])
        try flow.menu("cell.pack.1_2.21")
        XCTAssertEqual(flow.menuIds(), ["unfavorite", "silent", "schedule"])
        try flow.menu("cell.pack.1_3.31")
        XCTAssertEqual(flow.menuIds(), ["favorite", "silent", "schedule"])
        try flow.menu("cell.specific.41")
        XCTAssertEqual(flow.menuIds(), ["silent", "schedule"])
        flow.stub.chat?(.record(["restriction": .string(""), "canSchedule": .bool(false)]))
        flow.drain()
        try flow.menu("cell.pack.1_3.31")
        XCTAssertEqual(flow.menuIds(), ["favorite", "silent"])
        let menus = flow.stub.menuCount
        try flow.menu("cell.pack.1_2.22")
        XCTAssertEqual(flow.stub.menuCount, menus)
        let intro = try Flow(state: ["mode": .string("intro")])
        intro.publishPacks()
        try intro.menu("cell.recent.11")
        XCTAssertEqual(intro.stub.menuCount, 0)
    }

    func testMenuActions() throws {
        let flow = try Flow()
        flow.publishPacks(savedIds: ["21"], favLimit: 2)
        try flow.menu("cell.recent.11")
        flow.pick("viewSet")
        XCTAssertEqual(flow.stub.calls.last, "showFileSet m.recent.11")
        try flow.menu("cell.pack.1_2.21")
        flow.pick("unfavorite")
        XCTAssertEqual(Array(flow.stub.calls.suffix(2)), ["toast Chat.Context.Sticker.RemovedFromFavorites", "removeFavorite m.pack.21"])
        try flow.menu("cell.recent.11")
        flow.pick("favorite")
        XCTAssertEqual(flow.stub.calls.last, "addFavorite m.recent.11 2")
        flow.stub.favoriteReply?(.bool(true))
        flow.drain()
        XCTAssertEqual(flow.stub.calls.last, "toast Chat.Context.Sticker.AddedToFavorites")
        flow.publishPacks(savedIds: ["21", "11"], favLimit: 2)
        try flow.menu("cell.pack.1_3.31")
        flow.pick("favorite")
        XCTAssertEqual(Array(flow.stub.calls.suffix(2)), ["favoriteLimitNotice", "addFavorite m.pack.31 2"])
        flow.stub.favoriteReply?(.bool(true))
        flow.drain()
        XCTAssertEqual(flow.stub.calls.last, "addFavorite m.pack.31 2")
        flow.stub.favoriteReply?(.bool(false))
        flow.drain()
        XCTAssertEqual(flow.stub.calls.last, "toast UnknownError")
        flow.stub.premium?(.bool(true))
        flow.drain()
        try flow.menu("cell.pack.1_3.31")
        flow.pick("favorite")
        XCTAssertEqual(flow.stub.calls.last, "addFavorite m.pack.31 5")
        try flow.menu("cell.recent.11")
        flow.pick("silent")
        XCTAssertEqual(flow.stub.calls.last, "send m.recent.11 true false")
        try flow.menu("cell.recent.11")
        flow.pick("schedule")
        XCTAssertEqual(flow.stub.calls.last, "send m.recent.11 false true")
        try flow.menu("cell.recent.11")
        flow.pick("removeRecent")
        XCTAssertEqual(flow.stub.calls.last, "removeRecent m.recent.11")
    }

    func testClearRecentConfirms() throws {
        let flow = try Flow()
        flow.publishPacks()
        try flow.tap("clearRecent")
        XCTAssertEqual(Array(flow.stub.calls.suffix(2)), ["confirm Stickers.Confirm.ClearRecentHeader", "clearRecent"])
        let intro = try Flow(state: ["mode": .string("intro")])
        intro.publishPacks()
        XCTAssertNil(intro.find("clearRecent"))
    }

    func testSearch() throws {
        let flow = try Flow()
        flow.publishPacks()
        flow.query("  Cats ")
        XCTAssertEqual(flow.stub.searches, ["1|cats|"])
        XCTAssertTrue(flow.stub.calls.contains("cancelSearch"))
        XCTAssertEqual(flow.stub.calls.last, "scrollToTop")
        XCTAssertEqual(flow.find("tabs")?.style.margin?.top ?? 0, -46)
        XCTAssertNotNil(flow.find("searchLoading"))
        XCTAssertNil(flow.find("h.recent"))
        flow.query("dogs")
        XCTAssertEqual(flow.stub.searches.last, "2|dogs|")
        flow.replySearch(0, sections: [Flow.found(installed: false)])
        XCTAssertNil(flow.find("h.found.1_9"))
        flow.replySearch(1, sections: [])
        XCTAssertNotNil(flow.find("searchEmpty"))
        flow.replySearch(1, sections: [Flow.found(installed: false)])
        XCTAssertNotNil(flow.find("h.found.1_9"))
        XCTAssertNil(flow.find("searchEmpty"))
        flow.query("")
        XCTAssertEqual(flow.value("search"), .null)
        XCTAssertEqual(flow.find("tabs")?.style.margin?.top ?? 0, 0)
        XCTAssertNotNil(flow.find("h.recent"))
    }

    func testCategories() throws {
        let flow = try Flow()
        flow.publishPacks()
        flow.stub.categories?(.list([.record(["id": .string("7"), "title": .string("Love"), "media": .string("emoji:7"), "premium": .bool(false), "request": .string("❤️😍")])]))
        flow.drain()
        try flow.tap("category.7")
        XCTAssertEqual(flow.stub.searches.last, "1|❤️😍|7")
        XCTAssertNotNil(flow.find("closeCategory"))
        XCTAssertNil(flow.find("search"))
        try flow.tap("closeCategory")
        XCTAssertEqual(flow.value("search"), .null)
        XCTAssertNotNil(flow.find("search"))
        flow.query("x")
        XCTAssertNil(flow.find("category.7"))
    }

    func testCategoriesSitBesideTheFieldAndHideWhileItIsFocused() throws {
        let flow = try Flow()
        let layout = LayoutEngine(measurer: FixedMeasurer())
        func relayout() {
            layout.layout(flow.runtime.root, in: CGSize(width: 350, height: 600))
        }
        func field() throws -> CGRect {
            try XCTUnwrap(flow.find("search")).frameInRoot
        }
        func strip() throws -> CGRect {
            try XCTUnwrap(flow.find("category.1")?.ancestor(.hscroll)).frameInRoot
        }
        func focus(_ focused: Bool) throws {
            let search = try XCTUnwrap(flow.find("search"))
            flow.runtime.perform(action: try XCTUnwrap(search.style.onFocus), on: search, arguments: [.bool(focused), .bool(focused), .bool(false)])
            flow.drain()
            relayout()
        }
        func publishCategories(_ count: Int) {
            flow.stub.categories?(.list((1 ... count).map { .record(["id": .string("\($0)"), "title": .string("\($0)"), "media": .string("stickerPanel:g:\($0)"), "premium": .bool(false), "request": .string("\($0)")]) }))
            flow.drain()
            relayout()
        }
        flow.publishPacks()
        publishCategories(20)

        let rest = try field()
        XCTAssertFalse(rest.intersects(try strip()))
        let placeholder = try XCTUnwrap(flow.find("search")?.parent?.children.first { $0.kind == .text })
        XCTAssertEqual(rest.minX, 18)
        XCTAssertEqual(rest.width, 25 + CGFloat(placeholder.style.text.count * 7))
        XCTAssertEqual(try strip(), CGRect(x: rest.maxX, y: rest.minY, width: 342 - rest.maxX, height: 30))
        XCTAssertEqual(flow.find("search")?.ancestor(.hstack)?.style.background, .token("surface"))

        try focus(true)
        XCTAssertNil(flow.find("category.1"))
        XCTAssertEqual(try field(), CGRect(x: 8, y: rest.minY, width: 334, height: 30))
        try focus(false)
        XCTAssertEqual(try field(), rest)

        try flow.tap("category.2")
        relayout()
        let selected = try strip()
        XCTAssertEqual([selected.minX, selected.width], [43, 299])
        try flow.tap("closeCategory")

        publishCategories(2)
        XCTAssertEqual(try strip(), CGRect(x: rest.maxX, y: rest.minY, width: 342 - rest.maxX, height: 30))
        XCTAssertEqual(try field(), rest)

        flow.runtime.set("menuPanel", .bool(true))
        _ = flow.runtime.flush()
        XCTAssertNil(flow.find("search")?.ancestor(.hstack)?.style.background)
        XCTAssertNotNil(flow.find("search")?.ancestor(.zstack)?.ancestor(.zstack)?.descendant { $0.kind == .rect && $0.style.backdrop != .null })
    }

    func testFoundSetAddAndRemove() throws {
        let flow = try Flow()
        flow.publishPacks()
        flow.query("cats")
        flow.replySearch(0, sections: [Flow.found(installed: false)])
        try flow.tap("packAction.found.1_9")
        XCTAssertEqual(flow.stub.calls.last, "addPack 1_9")
        let added = flow.stub.calls.count
        flow.stub.addReply?(.string("1_9"))
        flow.drain()
        XCTAssertEqual(Array(flow.stub.calls.suffix(from: added)), ["cancelSearch", "scrollTo pack.1_9"])
        XCTAssertEqual(flow.value("search"), .null)
        XCTAssertEqual(flow.value("query"), .string(""))
        XCTAssertEqual(flow.value("selected"), .string("pack.1_9"))
        XCTAssertEqual(flow.stub.calls.last, "scrollTo pack.1_9")
        flow.query("cats")
        flow.replySearch(1, sections: [Flow.found(installed: true)])
        try flow.tap("packAction.found.1_9")
        XCTAssertEqual(flow.stub.calls.last, "removePack 1_9")
    }

    func testCreateTile() throws {
        let flow = try Flow(state: ["canCreate": .bool(true)])
        flow.publishPacks(create: true)
        try flow.tap("create.recent")
        XCTAssertEqual(flow.stub.calls.last, "createSticker")
    }

    func testLongPressAndDrag() throws {
        let flow = try Flow()
        flow.publishPacks()
        let cell = try XCTUnwrap(flow.find("cell.pack.1_2.21"))
        flow.runtime.perform(action: try XCTUnwrap(cell.style.onLongPress), on: cell)
        flow.drain()
        XCTAssertEqual(flow.stub.calls.last, "peek")
        try flow.drag("cell.pack.1_2.21", ended: true)
        XCTAssertEqual(flow.stub.calls.last, "drag m.pack.21 true")
        try flow.drag("cell.pack.1_2.22", ended: false)
        XCTAssertEqual(flow.stub.calls.last, "drag m.pack.21 true")
    }

    func testRestriction() throws {
        let flow = try Flow()
        flow.publishPacks()
        XCTAssertNil(flow.find("restriction"))
        flow.stub.chat?(.record(["restriction": .string("Stickers are restricted"), "canSchedule": .bool(true)]))
        flow.drain()
        XCTAssertNotNil(flow.find("restriction"))
        flow.stub.chat?(.record(["restriction": .string(""), "canSchedule": .bool(true)]))
        flow.drain()
        XCTAssertNil(flow.find("restriction"))
    }

    func testLifecycle() throws {
        let flow = try Flow()
        for event in ["willAppear", "willDisappear", "hostWillAppear", "hostWillDisappear", "prepare"] {
            flow.handle(event)
            XCTAssertEqual(flow.stub.calls.last, "visibility \(event)")
        }
    }

    func testReleaseAndRebuild() throws {
        let flow = try Flow()
        flow.publishPacks()
        flow.query("cats")
        flow.replySearch(0, sections: [Flow.found(installed: false)])
        flow.stub.released?(.bool(true))
        flow.drain()
        XCTAssertEqual(flow.value("live"), .bool(false))
        XCTAssertEqual(flow.stub.packsLive, [true, false])
        XCTAssertEqual(flow.value("search")?.asRecord?["loading"], .bool(true))
        flow.stub.released?(.bool(false))
        flow.drain()
        XCTAssertEqual(flow.value("live"), .bool(true))
        XCTAssertEqual(flow.stub.packsLive, [true, false, true])
        XCTAssertEqual(flow.stub.searches.last, "1|cats|")
        XCTAssertEqual(flow.stub.searches.count, 2)
    }

    func testEscapeToggleAndScrollup() throws {
        let flow = try Flow()
        flow.publishPacks()
        flow.handle("key", [.string("escape")])
        XCTAssertEqual(flow.stub.calls.last, "pass")
        flow.query("cats")
        flow.handle("key", [.string("escape")])
        XCTAssertNotEqual(flow.stub.calls.last, "pass")
        XCTAssertEqual(flow.value("search"), .null)
        XCTAssertEqual(flow.value("query"), .string(""))
        flow.handle("key", [.string("search")])
        XCTAssertEqual(flow.stub.calls.last, "pass")
        flow.handle("toggleSearch")
        XCTAssertEqual(flow.stub.calls.last, "focus search")
        flow.query("dogs")
        flow.handle("toggleSearch")
        XCTAssertEqual(flow.value("search"), .null)
        flow.query("dogs")
        try flow.tap("tab.pack.1_3")
        flow.handle("scrollup")
        XCTAssertEqual(flow.value("search"), .null)
        XCTAssertEqual(flow.value("selected"), .string(""))
        XCTAssertEqual(flow.stub.calls.last, "scrollToTop")
    }

    func testInsetsAndMenuPanel() throws {
        let flow = try Flow(state: ["bottomInset": .int(56), "menuPanel": .bool(false)])
        XCTAssertEqual(flow.runtime.document.meta["autoFocus"], .bool(false))
        XCTAssertEqual(flow.runtime.document.meta["noSwipe"], .string("tabs,searchBand"))
        XCTAssertNotNil(flow.find("tabs"))
        XCTAssertNotNil(flow.find("searchBand"))
        let grid = try XCTUnwrap(flow.find("grid"))
        var heights: [Double] = []
        for child in grid.children where child.kind == .spacer { heights.append(child.style.height ?? 0) }
        XCTAssertEqual(heights, [46, 56])
        var border = 0
        flow.find("tabs")?.forEachDescendant { if $0.kind == .rect && $0.style.height == 1 { border += 1 } }
        XCTAssertEqual(border, 1)
        flow.runtime.set("menuPanel", .bool(true))
        _ = flow.runtime.flush()
        border = 0
        flow.find("tabs")?.forEachDescendant { if $0.kind == .rect && $0.style.height == 1 { border += 1 } }
        XCTAssertEqual(border, 0)
    }

    func testSourcesStopWithTheScreen() throws {
        var stopped = 0
        var flow: Flow? = try Flow(onStop: { stopped += 1 })
        XCTAssertNotNil(flow?.runtime)
        flow?.runtime.stopSources()
        flow = nil
        XCTAssertGreaterThanOrEqual(stopped, 2)
    }

    private final class Stub {
        var calls: [String] = []
        var searches: [String] = []
        var searchReplies: [(Value) -> Void] = []
        var packs: ((Value) -> Void)?
        var packsLive: [Bool] = []
        var featured: ((Value) -> Void)?
        var categories: ((Value) -> Void)?
        var chat: ((Value) -> Void)?
        var released: ((Value) -> Void)?
        var top: ((Value) -> Void)?
        var premium: ((Value) -> Void)?
        var favoriteReply: ((Value) -> Void)?
        var addReply: ((Value) -> Void)?
        var menu: [LoomMenuItem] = []
        var menuCount = 0
        var menuReply: ((Value) -> Void)?
    }

    private final class Flow {
        let runtime: LoomRuntime
        let stub = Stub()

        init(state: [String: Value] = [:], onStop: @escaping () -> Void = {}) throws {
            let stub = self.stub
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("stickerPanel.packs") { args, _, update in
                stub.packsLive.append(args[0].isTruthy)
                if args[0].isTruthy { stub.packs = update }
                return onStop
            }
            libraries.implementSource("stickerPanel.featured") { args, _, update in
                if args[0].isTruthy { stub.featured = update }
                return {}
            }
            libraries.implementSource("stickerPanel.categories") { _, _, update in
                stub.categories = update
                return {}
            }
            libraries.implementSource("stickerPanel.chat") { _, _, update in
                stub.chat = update
                update(.record(["restriction": .string(""), "canSchedule": .bool(true)]))
                return {}
            }
            libraries.implementSource("stickerPanel.released") { _, _, update in
                stub.released = update
                return onStop
            }
            libraries.implementSource("stickerPanel.topSection") { _, _, update in
                stub.top = update
                return {}
            }
            libraries.implementSource("account.isPremium") { _, _, update in
                stub.premium = update
                update(.bool(false))
                return {}
            }
            libraries.implementAction("stickerPanel.visibility") { args, _ in stub.calls.append("visibility \(args[0].text)") }
            libraries.implementAction("stickerPanel.search") { args, call in
                stub.searches.append("\(args[1].asInt ?? -1)|\(args[2].text)|\(args[3].text)")
                stub.searchReplies.append { result in call.send(args[0].text, [args[1], result]) }
            }
            libraries.implementAction("stickerPanel.cancelSearch") { _, _ in stub.calls.append("cancelSearch") }
            libraries.implement("stickerPanel.rows") { args in
                var rows: [Value] = []
                for case let .record(section) in args[0].asList ?? [] {
                    let id = section["id"]?.text ?? ""
                    var head = section
                    head["items"] = nil
                    var cells: [Value] = []
                    if section["create"]?.isTruthy == true {
                        cells.append(.record(["create": .bool(true), "id": .string("create." + id), "x": .int(5), "y": .int(0)]))
                    }
                    cells.append(contentsOf: section["items"]?.asList ?? [])
                    rows.append(.record(["id": .string("h." + id), "kind": .string("header"), "height": .int(35), "section": .record(head)]))
                    rows.append(.record(["id": .string("l." + id + ".0"), "kind": .string("line"), "height": .int(65), "section": .record(head), "cells": .list(cells)]))
                }
                return .list(rows)
            }
            libraries.implementAction("stickerPanel.pinMenu") { _, _ in }
            libraries.implementAction("stickerPanel.scrollTo") { args, _ in stub.calls.append("scrollTo \(args[0].text)") }
            libraries.implementAction("stickerPanel.scrollToTop") { _, _ in stub.calls.append("scrollToTop") }
            libraries.implementAction("stickerPanel.send") { args, _ in stub.calls.append("send \(args[0].text) \(args[1].isTruthy) \(args[2].isTruthy)") }
            libraries.implementAction("stickerPanel.premiumPreview") { args, _ in stub.calls.append("premiumPreview \(args[0].text)") }
            libraries.implementAction("stickerPanel.showPack") { args, _ in stub.calls.append("showPack \(args[0].text)") }
            libraries.implementAction("stickerPanel.showFileSet") { args, _ in stub.calls.append("showFileSet \(args[0].text)") }
            libraries.implementAction("stickerPanel.addPack") { args, call in
                stub.calls.append("addPack \(args[1].text)")
                stub.addReply = { call.send(args[0].text, [$0]) }
            }
            libraries.implementAction("stickerPanel.removePack") { args, _ in stub.calls.append("removePack \(args[0].text)") }
            libraries.implementAction("stickerPanel.archivePack") { args, _ in stub.calls.append("archivePack \(args[0].text)") }
            libraries.implementAction("stickerPanel.movePack") { args, _ in stub.calls.append("movePack \(args[0].text) \(args[1].text) \(args[2].isTruthy)") }
            libraries.implementAction("stickerPanel.clearRecent") { _, _ in stub.calls.append("clearRecent") }
            libraries.implementAction("stickerPanel.removeRecent") { args, _ in stub.calls.append("removeRecent \(args[0].text)") }
            libraries.implementAction("stickerPanel.addFavorite") { args, call in
                stub.calls.append("addFavorite \(args[1].text) \(args[2].asInt ?? -1)")
                stub.favoriteReply = { call.send(args[0].text, [$0]) }
            }
            libraries.implementAction("stickerPanel.removeFavorite") { args, _ in stub.calls.append("removeFavorite \(args[0].text)") }
            libraries.implementAction("stickerPanel.favoriteLimitNotice") { _, _ in stub.calls.append("favoriteLimitNotice") }
            libraries.implementAction("stickerPanel.createSticker") { _, _ in stub.calls.append("createSticker") }
            libraries.implementAction("stickerPanel.drag") { args, _ in stub.calls.append("drag \(args[0].text) \(args[1].isTruthy)") }
            libraries.implementAction("stickerPanel.peek") { _, _ in stub.calls.append("peek") }
            libraries.implementAction("ui.pass") { _, _ in stub.calls.append("pass") }
            libraries.implementAction("ui.toast") { args, _ in stub.calls.append("toast \(args[0].text)") }
            libraries.implementAction("ui.focus") { args, _ in stub.calls.append("focus \(args[0].text)") }
            libraries.implementAction("ui.confirm") { args, call in
                stub.calls.append("confirm \(args[1].text)")
                call.send(args[0].text, [])
            }
            libraries.implementAction("ui.menu") { args, call in
                stub.menu = LoomMenuItem.parse(args[1])
                stub.menuCount += 1
                stub.menuReply = { call.send(args[0].text, [$0]) }
            }
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.stickers.loom")
            let document = try LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: try Document(data: document.encoded()), lazy: false, libraries: libraries, trust: .app)
            for (name, value) in state { runtime.set(name, value) }
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func item(_ id: String, media: String, premium: Bool = false, set: Bool = true, height: Int = 60) -> Value {
            .record(["id": .string(id), "media": .string(media), "premium": .bool(premium), "w": .int(60), "h": .int(height), "label": .string(""), "set": .bool(set)])
        }

        static func section(_ id: String, kind: String, title: String = "", packId: String = "", installed: Bool = false, create: Bool = false, subtitle: String = "", items: [Value]) -> Value {
            .record(["id": .string(id), "kind": .string(kind), "title": .string(title), "packId": .string(packId), "installed": .bool(installed), "create": .bool(create), "subtitle": .string(subtitle), "items": .list(items)])
        }

        static func tab(_ id: String, kind: String, packId: String = "") -> Value {
            .record(["id": .string(id), "kind": .string(kind), "label": .string(id), "packId": .string(packId), "media": .string(kind == "pack" ? "stickerPanel:t:" + packId : "")])
        }

        static func found(installed: Bool) -> Value {
            section("found.1_9", kind: "found", title: "Cats", packId: "1_9", installed: installed, subtitle: "5 stickers", items: [item("91", media: "m.found.91")])
        }

        func publishPacks(savedIds: [String] = [], favLimit: Int = 5, create: Bool = false) {
            stub.packs?(.record([
                "sections": .list([
                    Flow.section("saved", kind: "saved", items: [Flow.item("1", media: "m.saved.1")]),
                    Flow.section("recent", kind: "recent", create: create, items: [Flow.item("11", media: "m.recent.11")]),
                    Flow.section("specific", kind: "specific", title: "Group", packId: "1_4", items: [Flow.item("41", media: "m.specific.41")]),
                    Flow.section("pack.1_2", kind: "pack", title: "Cats", packId: "1_2", installed: true, items: [Flow.item("21", media: "m.pack.21"), Flow.item("22", media: "m.pack.22", premium: true, height: 31)]),
                    Flow.section("pack.1_3", kind: "pack", title: "Dogs", packId: "1_3", installed: true, items: [Flow.item("31", media: "m.pack.31")]),
                ]),
                "tabs": .list([
                    Flow.tab("saved", kind: "saved"),
                    Flow.tab("recent", kind: "recent"),
                    Flow.tab("specific", kind: "specific", packId: "1_4"),
                    Flow.tab("pack.1_2", kind: "pack", packId: "1_2"),
                    Flow.tab("pack.1_3", kind: "pack", packId: "1_3"),
                ]),
                "savedIds": .list(savedIds.map { .string($0) }),
                "favLimit": .int(favLimit),
                "favPremiumLimit": .int(5),
            ]))
            drain()
        }

        func publishFeatured(show: Bool, unread: Bool) {
            stub.featured?(.record(["show": .bool(show), "unread": .bool(unread)]))
            drain()
        }

        func replySearch(_ index: Int, sections: [Value], loading: Bool = false) {
            stub.searchReplies[index](.record(["loading": .bool(loading), "sections": .list(sections)]))
            drain()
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

        func firstMove() -> Element? {
            _ = runtime.flush()
            var found: Element?
            runtime.root.forEachDescendant { element in
                if found == nil, element.style.onMove != nil { found = element }
            }
            return found
        }

        func tabIds() -> [String] {
            _ = runtime.flush()
            var ids: [String] = []
            runtime.root.forEachDescendant { element in
                if element.style.id.hasPrefix("tab."), element.style.onTap != nil { ids.append(element.style.id) }
            }
            return ids
        }

        func menuIds() -> [String] {
            stub.menu.map { $0.reply.text }
        }

        func drain() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            _ = runtime.flush()
        }

        func handle(_ name: String, _ arguments: [Value] = []) {
            _ = runtime.handle(name, arguments)
            drain()
        }

        func query(_ text: String) {
            runtime.set("query", .string(text))
            handle("queryChanged", [.string(text)])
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
