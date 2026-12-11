import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-466..S-468, NewsView header of NewsController):
// - the 50 pt status bar centres the medium 14 pt "News" title; a 30x30 More button (accent chat-actions icon, VoiceOver "More", scale on click) sits 14 pt from the trailing edge
// - More opens on mouse down: Reload Feed (menu_reload) reloads the current tab's feed; Mark All as Read (menu_read) marks the Added feed read; a separator; Compact and Expanded with a checkmark on the current display mode, each calling changeDisplayMode
// - the search field sits 10 pt from both edges at y 50, 30 pt tall, on the background colour with a 1 pt border@0.75: its focus state opens the News search panel and none closes it (SearchInteractions state), typed text reaches news.search, the responder flag sets context.isInGlobalSearch (responderModified)
// - while news.search loads, the field shows its spinner (isLoading); closing the search clears it
// - Escape (NewsController window handler): with the field at rest it focuses the field; focused with text it clears the text and leaves the focus state; Cmd+F (focusSearch) focuses it and puts the given text in
// - the For You / Added tabs sit 10 pt below the search field, 36 pt tall, 10 pt from both edges; the header is 136 pt
// - picking the other tab selects its page (SectionViewController.select, then didSelectPage); picking the current tab scrolls that feed to the top (Added jumps to its newest posts)
// - swiping the pages moves the tab selection and the tabs pill follows the swipe continuously (SectionViewController.selectorPositionHandler)
// - the two feeds are the pages of a Pager (For You, Added) whose top corners are rounded and which fades out while the search panel is shown
// - while the search panel is shown the tabs fade out (0.2 s when animated) and fade back in when it closes
// - scrolling over the header scrolls the active feed (or the search results)

final class NewsHomeFlowTests: XCTestCase {
    func testHeaderMatchesTheLegacyGeometry() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 520, height: 600))
        let search = try flow.element("search")
        XCTAssertEqual(search.kind, .searchField)
        XCTAssertEqual(search.style.placeholder, "SearchField.Search")
        XCTAssertEqual(search.style.background, ColorRef("card"))
        XCTAssertEqual(search.style.borderWidth, 1)
        XCTAssertEqual(search.frame.minX, 10)
        XCTAssertEqual(search.frame.width, 500)
        XCTAssertEqual(try XCTUnwrap(search.parent).frame.minY, 50)
        XCTAssertEqual(try XCTUnwrap(search.parent).frame.height, 30)
        XCTAssertEqual(search.frame.height, 30)
        let more = try flow.element("more")
        XCTAssertEqual(more.frame.width, 30)
        XCTAssertEqual(more.frame.height, 30)
        let tabs = try flow.element("tabs")
        XCTAssertEqual(tabs.kind, .segments)
        XCTAssertEqual(tabs.frame.minY, 80)
        XCTAssertEqual(tabs.frame.maxY, 136)
        XCTAssertEqual((tabs.style.steps.asList ?? []).map { $0.text }, ["News.Controller.ForYou", "News.Controller.Added"])
        XCTAssertEqual(try flow.element("title").style.text, "News.Controller.News")
        let pager = try flow.element("pager")
        XCTAssertTrue(pager.isPager)
        XCTAssertEqual(pager.pageCount, 2)
        XCTAssertEqual(pager.frame.width, 520)
        XCTAssertEqual(pager.frame.height, 600)
    }

    func testMoreMenuListsTheLegacyItemsAndChecksTheCurrentMode() throws {
        let flow = try Flow()
        let more = try flow.element("more")
        XCTAssertTrue(more.style.tapOnPress)
        XCTAssertEqual(more.children.first?.style.image, "icon.chatActionsText")
        try flow.tap("more")
        XCTAssertEqual(flow.menu.map { $0.title }, ["News.Controller.ReloadFeed", "News.Controller.MarkAllRead", "News.Settings.Title", "", "News.Controller.Compact", "News.Controller.Expanded"])
        XCTAssertEqual(flow.menu.map { $0.icon }, ["menu_reload", "menu_read", "menu_gear", nil, nil, nil])
        XCTAssertEqual(flow.menu.map { $0.image }, ["", "", "", "", "icon.newsMenuCompact", "icon.newsMenuExpanded"])
        XCTAssertEqual(flow.menu.map { $0.separator }, [false, false, false, true, false, false])
        XCTAssertEqual(flow.menu.map { $0.checked }, [false, false, false, false, true, false])
        flow.update(mode: 1)
        try flow.tap("more")
        XCTAssertEqual(flow.menu.map { $0.checked }, [false, false, false, false, false, true])
    }

    func testMenuPicksRunTheLegacyActions() throws {
        let flow = try Flow()
        for pick in ["reload", "read", "compact", "expanded"] {
            try flow.tap("more")
            flow.pick(pick)
        }
        XCTAssertEqual(flow.calls, ["reloadFeed", "markAllRead", "setMode 0", "setMode 1"])
    }

    func testTheReaderKeepsTheSidebarCompact() throws {
        let flow = try Flow()
        flow.update(mode: 0, hasReader: true)
        flow.update(width: 380, height: 600)
        try flow.tap("more")
        XCTAssertEqual(flow.menu.map { $0.title }, ["News.Controller.ReloadFeed", "News.Controller.MarkAllRead", "News.Settings.Title"])
        flow.handle("magnify", [.double(0.5), .bool(false), .double(300), .bool(false)])
        XCTAssertTrue(flow.calls.isEmpty)
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
    }

    func testPickingAnotherTabSelectsItAndTheCurrentTabScrollsToTop() throws {
        let flow = try Flow()
        try flow.pickSegment(1, changed: true)
        XCTAssertEqual(flow.calls, ["selectTab 1"])
        try flow.pickSegment(1, changed: false)
        XCTAssertEqual(flow.calls, ["selectTab 1", "selectTab 1"])
        try flow.pickSegment(0, changed: true)
        try flow.pickSegment(0, changed: false)
        XCTAssertEqual(flow.calls, ["selectTab 1", "selectTab 1", "selectTab 0", "selectTab 0"])
    }

    func testSwipingThePagesMovesTheTabsAndThePillFollowsTheSwipe() throws {
        let flow = try Flow()
        XCTAssertEqual(try flow.element("tabs").style.value, 0)
        let pager = try flow.element("pager")
        flow.runtime.perform(action: try XCTUnwrap(pager.style.onPage), on: pager, arguments: [.double(0.4), .bool(false)])
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.runtime.value(of: "pos"), .double(0.4))
        XCTAssertEqual(try flow.element("tabs").style.value, 0)
        runtimePerformChange(flow, pager, 1)
        XCTAssertEqual(flow.calls, ["selectTab 1"])
        XCTAssertEqual(try flow.element("tabs").style.value, 1)
        XCTAssertEqual(flow.runtime.value(of: "pos"), .int(1))
    }

    func testHostPickMovesThePager() throws {
        let flow = try Flow()
        flow.handle("pick", [.int(1)])
        XCTAssertEqual(flow.runtime.value(of: "page"), .int(1))
        XCTAssertEqual(try flow.element("tabs").style.value, 1)
        XCTAssertEqual(flow.calls, ["selectTab 1"])
    }

    func testTabsFadeWhileSearchingAndThePanelHidesThePages() throws {
        let flow = try Flow()
        XCTAssertEqual(try flow.element("tabs").style.opacity, 1)
        flow.searching(true, animated: true)
        XCTAssertEqual(try flow.element("tabs").style.opacity, 0)
        flow.handle("searchPanel", [.bool(true), .bool(true)])
        XCTAssertTrue(flow.contains("searchPanel"))
        flow.handle("searchPanel", [.bool(false), .bool(true)])
        XCTAssertFalse(flow.contains("searchPanel"))
        flow.searching(false, animated: false)
        XCTAssertEqual(try flow.element("tabs").style.opacity, 1)
        XCTAssertTrue(flow.calls.isEmpty)
    }

    func testPinchInsideTheFeedsScalesTheActivePageAndStepsTheDisplayMode() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        flow.handle("insets", [.double(48)])
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        XCTAssertEqual(flow.calls, ["setMode 0"])
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, scale(at: 0.75), accuracy: 0.000001)
        XCTAssertEqual(try flow.element("news_pinch1").style.scale, 1)
        XCTAssertEqual(try flow.element("news_chrome_pinch0").style.scale, scale(at: 0.75), accuracy: 0.000001)
        XCTAssertEqual(try flow.element("news_chrome_pinch1").style.scale, 1)
        XCTAssertEqual(try flow.element("news_pinch0").style.animation, 0)
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        XCTAssertEqual(flow.calls, ["setMode 0"])
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, scale(at: 0.5), accuracy: 0.000001)
        flow.handle("magnify", [.double(0), .bool(true), .double(300), .bool(false)])
        XCTAssertEqual(flow.calls, ["setMode 0"])
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
        XCTAssertEqual(try flow.element("news_pinch0").style.animation, 0.18)
        XCTAssertEqual(try flow.element("news_chrome_pinch0").style.animation, 0.18)
        flow.handle("magnify", [.double(0.5), .bool(false), .double(300), .bool(false)])
        XCTAssertEqual(flow.calls, ["setMode 0", "setMode 1"])
    }

    private func scale(at ratio: Double) -> CGFloat {
        CGFloat(1 + 0.04 * tanh(log(ratio) / -log(0.8)))
    }

    func testPinchRearmsNearNeutralAndWhenItsDirectionReverses() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        for delta in [-0.25, -0.125, 0.25, 0.1, -0.25, 0.625] {
            flow.handle("magnify", [.double(delta), false, 300, false])
        }
        XCTAssertEqual(flow.calls, ["setMode 0", "setMode 0", "setMode 1"])
    }

    func testReducedMotionKeepsTheScaleWithoutSuppressingModeChanges() throws {
        let flow = try Flow(reduceMotion: true)
        flow.update(width: 520, height: 600)
        flow.handle("magnify", [.double(-0.25), false, 300, false])
        XCTAssertEqual(flow.calls, ["setMode 0"])
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
    }

    func testTheRootGestureActionRunsThePinchHandlerWithThePointerInTheDocument() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        var found: Element? = flow.runtime.root.style.onMagnify != nil ? flow.runtime.root : nil
        flow.runtime.root.forEachDescendant { if found == nil, $0.style.onMagnify != nil { found = $0 } }
        let root = try XCTUnwrap(found)
        let action = try XCTUnwrap(root.style.onMagnify)
        flow.runtime.perform(action: action, on: root, arguments: [.double(-0.25), .bool(false), .double(10), .double(300), .bool(false)])
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.calls, ["setMode 0"])
        flow.runtime.perform(action: action, on: root, arguments: [.double(0), .bool(true), .double(10), .double(300), .bool(false)])
        _ = flow.runtime.flush()
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
    }

    func testPinchFollowsTheSelectedPageAndStopsWhenThePageChanges() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        flow.handle("pick", [.int(1)])
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        XCTAssertEqual(try flow.element("news_pinch1").style.scale, scale(at: 0.75), accuracy: 0.000001)
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
        flow.handle("pick", [.int(0)])
        let calls = flow.calls
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        XCTAssertEqual(flow.calls, calls)
        XCTAssertEqual(try flow.element("news_pinch1").style.scale, 1)
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
    }

    func testPinchOverTheHeaderOrBelowTheFeedsIsIgnoredForTheWholeGesture() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        flow.handle("insets", [.double(48)])
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(100), .bool(false)])
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        flow.handle("magnify", [.double(0), .bool(true), .double(300), .bool(false)])
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(570), .bool(false)])
        XCTAssertEqual(flow.calls, [])
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
    }

    func testPinchWorksWhileTheSearchPanelIsShown() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        flow.searching(true, animated: false)
        flow.handle("searchPanel", [.bool(true), .bool(false)])
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        XCTAssertEqual(flow.calls, ["setMode 0"])
    }

    func testCancelledPinchRestoresTheScaleWithoutAStep() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        flow.handle("magnify", [.double(-0.25), .bool(true), .double(300), .bool(true)])
        XCTAssertEqual(flow.calls, ["setMode 0"])
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
    }

    func testPinchResetOnAppearForgetsAStaleIgnoredGesture() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        flow.handle("pinchCancel")
        flow.handle("pinchReset")
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        XCTAssertEqual(flow.calls, ["setMode 0", "setMode 0"])
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, scale(at: 0.75), accuracy: 0.000001)
    }

    func testPinchScalesTheSearchPanelWhileItIsShown() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        flow.searching(true, animated: false)
        flow.handle("searchPanel", [.bool(true), .bool(false)])
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        XCTAssertEqual(try flow.element("news_search_pinch").style.scale, scale(at: 0.75), accuracy: 0.000001)
        flow.handle("magnify", [.double(0), .bool(true), .double(300), .bool(false)])
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(100), .bool(false)])
        XCTAssertEqual(try flow.element("news_search_pinch").style.scale, scale(at: 0.75), accuracy: 0.000001)
        flow.handle("magnify", [.double(0), .bool(true), .double(300), .bool(false)])
        XCTAssertEqual(try flow.element("news_search_pinch").style.scale, 1)
    }

    func testPinchCancelFromTheHostIgnoresTheRestOfTheGesture() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        flow.handle("pinchCancel")
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
        flow.handle("magnify", [.double(-0.25), .bool(false), .double(300), .bool(false)])
        XCTAssertEqual(flow.calls, ["setMode 0"])
        XCTAssertEqual(try flow.element("news_pinch0").style.scale, 1)
    }

    func testSearchHidesAndDisablesThePagesAndFadesThemWithTheGivenDuration() throws {
        let flow = try Flow()
        XCTAssertFalse(try flow.element("pager").style.disabled)
        flow.searching(true, animated: true)
        XCTAssertTrue(try flow.element("pager").style.disabled)
        flow.handle("searchPanel", [.bool(true), .bool(true)])
        XCTAssertEqual(try flow.element("news_page_content0").style.opacity, 0)
        XCTAssertEqual(try flow.element("news_page_content0").style.animation, 0.2)
        XCTAssertEqual(try flow.element("news_page_content1").style.opacity, 0)
        XCTAssertEqual(try flow.element("news_chrome0").style.opacity, 0)
        flow.handle("searchPanel", [.bool(false), .bool(false)])
        XCTAssertEqual(try flow.element("news_page_content0").style.opacity, 1)
        XCTAssertEqual(try flow.element("news_page_content0").style.animation, 0)
        XCTAssertEqual(try flow.element("news_chrome0").style.opacity, 1)
    }

    func testThePagesLeaveTheAccessibilityTreeWhileTheSearchPanelCoversThem() throws {
        let flow = try Flow()
        XCTAssertFalse(try flow.element("page0").style.hidden)
        flow.handle("pagesGone", [.bool(true)])
        XCTAssertTrue(try flow.element("page0").style.hidden)
        XCTAssertTrue(try flow.element("page1").style.hidden)
        flow.handle("pagesGone", [.bool(false)])
        XCTAssertFalse(try flow.element("page0").style.hidden)
    }

    func testTheTabsCannotBeHitWhileTheyAreFadedOutBySearch() throws {
        let flow = try Flow()
        XCTAssertFalse(try flow.element("tabs").style.disabled)
        flow.searching(true, animated: true)
        XCTAssertTrue(try flow.element("tabs").style.disabled)
        flow.searching(false, animated: true)
        XCTAssertFalse(try flow.element("tabs").style.disabled)
    }

    func testTheHeaderComesFirstInTheDocumentSoVoiceOverReadsItBeforeTheFeeds() throws {
        let flow = try Flow()
        var order: [String] = []
        flow.runtime.root.forEachDescendant { if ["header", "pager"].contains($0.style.id) { order.append($0.style.id) } }
        XCTAssertEqual(order, ["header", "pager"])
    }

    func testSearchPanelStartsBelowTheSearchFieldAndItsTransitionFollowsTheMode() throws {
        let flow = try Flow()
        flow.update(width: 520, height: 600)
        flow.handle("searchMode", [.bool(true)])
        flow.handle("searchPanel", [.bool(true), .bool(true)])
        XCTAssertFalse(try flow.element("searchPanel").style.transition.isEmpty)
        flow.handle("searchMode", [.bool(false)])
        XCTAssertTrue(try flow.element("searchPanel").style.transition.isEmpty)
        flow.handle("searchPanel", [.bool(false), .bool(false)])
        flow.handle("searchPanel", [.bool(true), .bool(false)])
        XCTAssertTrue(try flow.element("searchPanel").style.transition.isEmpty)
    }

    func testSearchFieldFocusOpensAndClosesTheSearchOnce() throws {
        let flow = try Flow()
        try flow.focus(focused: false, responder: true)
        try flow.focus(focused: true, responder: true, animated: true)
        try flow.focus(focused: true, responder: false)
        try flow.focus(focused: false, responder: false, animated: false)
        XCTAssertEqual(flow.calls, ["searchResponder true", "searchState true true", "searchResponder false", "searchState false false"])
        XCTAssertEqual(flow.runtime.value(of: "searchFocused"), .bool(false))
    }

    func testTypedTextReachesTheSearchPanel() throws {
        let flow = try Flow()
        let search = try flow.element("search")
        flow.runtime.writeBinding(search, .string("tech"))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.runtime.value(of: "query"), .string("tech"))
        XCTAssertEqual(flow.calls, ["search tech"])
    }

    func testLoadingDrivesTheFieldSpinner() throws {
        let flow = try Flow()
        XCTAssertFalse(try flow.element("search").style.loading)
        flow.handle("search", [.string("tech")])
        XCTAssertTrue(try flow.element("search").style.loading)
        flow.handle("search", [.string("")])
        XCTAssertFalse(try flow.element("search").style.loading)
    }

    func testFocusSearchFocusesTheFieldAndSetsTheText() throws {
        let flow = try Flow()
        flow.handle("focusSearch", [.null])
        XCTAssertEqual(flow.focused, ["search"])
        XCTAssertEqual(flow.runtime.value(of: "query"), .string(""))
        XCTAssertTrue(flow.calls.isEmpty)
        flow.handle("focusSearch", [.string("ai")])
        XCTAssertEqual(flow.focused, ["search", "search"])
        XCTAssertEqual(flow.runtime.value(of: "query"), .string("ai"))
        XCTAssertEqual(flow.calls, ["search ai"])
    }

    func testCancelSearchResignsAndClearsTheText() throws {
        let flow = try Flow()
        flow.handle("focusSearch", [.string("ai")])
        flow.handle("cancelSearch")
        XCTAssertEqual(flow.unfocused, 1)
        XCTAssertEqual(flow.runtime.value(of: "query"), .string(""))
        XCTAssertEqual(try flow.element("search").style.text, "")
    }

    func testSourceDisposesWithTheHeader() throws {
        var cancellations = 0
        var flow: Flow? = try Flow(onCancel: { cancellations += 1 })
        XCTAssertNotNil(flow?.runtime)
        flow = nil
        XCTAssertEqual(cancellations, 1)
    }

    private func runtimePerformChange(_ flow: Flow, _ pager: Element, _ index: Int) {
        flow.runtime.perform(action: pager.style.onChange!, on: pager, arguments: [.int(index)])
        _ = flow.runtime.flush()
    }

    private final class Flow {
        let runtime: LoomRuntime
        private let stub: Stub

        var calls: [String] { stub.calls }
        var focused: [String] { stub.focused }
        var unfocused: Int { stub.unfocused }
        var menu: [LoomMenuItem] { stub.menu }

        init(reduceMotion: Bool = false, onCancel: @escaping () -> Void = {}) throws {
            let stub = Stub()
            self.stub = stub
            let libraries = LoomTelegramLibraries.registry()
            NewsHomeDocument.registerDefaults(libraries)
            libraries.implementSource("newsHome.state") { _, _, update in
                stub.update = update
                update(Self.state(mode: 0))
                return onCancel
            }
            libraries.implementAction("newsHome.selectTab") { args, _ in stub.calls.append("selectTab \(args[0].asInt ?? -1)") }
            libraries.implementAction("newsHome.reloadFeed") { _, _ in stub.calls.append("reloadFeed") }
            libraries.implementAction("newsHome.markAllRead") { _, _ in stub.calls.append("markAllRead") }
            libraries.implementAction("newsHome.setMode") { args, _ in stub.calls.append("setMode \(args[0].asInt ?? -1)") }
            libraries.implementAction("newsHome.search") { args, _ in stub.calls.append("search \(args[0].text)") }
            libraries.implementAction("newsHome.searchState") { args, _ in stub.calls.append("searchState \(args[0].isTruthy) \(args[1].isTruthy)") }
            libraries.implementAction("newsHome.searchResponder") { args, _ in stub.calls.append("searchResponder \(args[0].isTruthy)") }
            libraries.implement("newsHome.pinchMath") { NewsHomeDocument.pinchMath($0, reduceMotion: reduceMotion) }
            libraries.implementAction("ui.focus") { args, _ in stub.focused.append(args[0].text) }
            libraries.implementAction("ui.unfocus") { _, _ in stub.unfocused += 1 }
            libraries.implementAction("ui.menu") { args, call in
                stub.menu = LoomMenuItem.parse(args[1])
                stub.reply = { call.send(args[0].text, [$0]) }
            }
            runtime = try NewsHomeDocument.runtime(libraries: libraries)
        }

        static func state(mode: Int, hasReader: Bool = false) -> Value {
            .record(["mode": .int(mode), "hasReader": .bool(hasReader)])
        }

        func update(mode: Int, hasReader: Bool = false) {
            stub.update?(Self.state(mode: mode, hasReader: hasReader))
            _ = runtime.flush()
        }

        func update(width: Int, height: Int) {
            runtime.set("width", .int(width))
            runtime.set("height", .int(height))
            _ = runtime.flush()
        }

        func searching(_ visible: Bool, animated: Bool) {
            _ = runtime.handle("searching", [.bool(visible), .bool(animated)])
            _ = runtime.flush()
        }

        func handle(_ name: String, _ arguments: [Value] = []) {
            _ = runtime.handle(name, arguments)
            _ = runtime.flush()
        }

        func focus(focused: Bool, responder: Bool, animated: Bool = true) throws {
            let search = try element("search")
            runtime.perform(action: try XCTUnwrap(search.style.onFocus), on: search, arguments: [.bool(focused), .bool(responder), .bool(animated)])
            _ = runtime.flush()
        }

        func contains(_ id: String) -> Bool {
            var found = false
            runtime.root.forEachDescendant { if $0.style.id == id { found = true } }
            return found
        }

        func element(_ id: String) throws -> Element {
            var found: Element?
            runtime.root.forEachDescendant { element in
                if found == nil, element.style.id == id { found = element }
            }
            return try XCTUnwrap(found)
        }

        func tap(_ id: String) throws {
            let element = try element(id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func pick(_ id: String) {
            guard let item = stub.menu.first(where: { $0.reply == .string(id) }) else {
                XCTFail("no menu item \(id)")
                return
            }
            stub.reply?(item.reply)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            _ = runtime.flush()
        }

        func pickSegment(_ index: Int, changed: Bool) throws {
            let tabs = try element("tabs")
            if changed {
                runtime.perform(action: try XCTUnwrap(tabs.style.onChange), on: tabs, arguments: [.int(index)])
            }
            runtime.perform(action: try XCTUnwrap(tabs.style.onTap), on: tabs, arguments: [.int(index)])
            _ = runtime.flush()
        }

        private final class Stub {
            var update: ((Value) -> Void)?
            var calls: [String] = []
            var focused: [String] = []
            var unfocused = 0
            var menu: [LoomMenuItem] = []
            var reply: ((Value) -> Void)?
        }
    }
}
