@testable import ChatListRules
import InputDataUI
import LoomCore
import ThemeTestSupport
import PlatformServices
import PlatformMac
import AppKit
@testable import LoomUI
import TelegramCore
import XCTest
@testable import ChatListUI

final class ChatListLoomSelectionMacTests: XCTestCase {
    func testUploadProgressKeepsItsLayerAndItsAnimation() throws {
        TestTheme.scaledOnce
        let peer = EnginePeer(ChatListLoomBench.sampleUsers(1)[0]), list = try KeyboardList(selected: 1, height: 280), view = list.view
        list.show(.uploadingFile(progress: 1), of: peer)
        let id = "chatlist-activity:chat-1", first = try XCTUnwrap(view.element(withId: id))
        func pieces(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(pieces) }
        func layers() -> [CALayer] { view.attachmentLayers(id: id).flatMap(pieces) }
        let barLayer = try XCTUnwrap(layers().first { $0.animation(forKey: "transform.translation.x") is CAKeyframeAnimation })
        for progress: Int32 in [15, 50, 98] { list.show(.uploadingFile(progress: progress), of: peer) }
        XCTAssertTrue(view.element(withId: id) === first && layers().contains { $0 === barLayer } && barLayer.superlayer != nil)
        list.show(.recordingVoice, of: peer)
        _ = try XCTUnwrap(view.element(withId: id))
        let fades = layers().compactMap { $0.animation(forKey: "opacity") as? CAKeyframeAnimation }
        XCTAssertEqual(fades.count, 3)
        XCTAssertTrue(fades.allSatisfy { abs($0.duration - 0.7) < 0.001 && $0.repeatCount > 1 })
        let changes = try fades.map { try XCTUnwrap($0.values?.last as? Double) - XCTUnwrap($0.values?.first as? Double) }
        XCTAssertTrue(changes.contains { $0 > 0.9 } && changes.contains { $0 < -0.9 })
    }

    func testARowFollowsTheTrackpadAndStaysOpen() throws {
        let swipeList = try KeyboardList(selected: 2, height: 700, swipeable: true), sview = swipeList.view
        var sample = 0.0, translation: CGFloat = 0, content: CALayer?
        sview.revealScrollInverted = { true }; sview.revealSampleClock = { sample += 0.012; return sample }
        let row = try XCTUnwrap(sview.element(withId: "chat-1")), frame = sview.rect(of: row), point = CGPoint(x: frame.midX, y: frame.midY)
        func wheel(_ phase: Int64, x: Int32 = 0, y: Int32 = 0, momentum: Int64 = 0) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        sview.scrollWheel(with: try wheel(1), at: point)
        for (x, y) in [(Int32(-17), Int32(3)), (-24, -30), (-8, 4), (-12, -2), (9, 3)] {
            let event = try wheel(2, x: x, y: y); translation += event.scrollingDeltaX
            sview.scrollWheel(with: event, at: point)
            let layers = sview.attachmentLayers(id: "chat-1"); content = content ?? layers.last
            XCTAssertEqual(try XCTUnwrap(content).convert(CGPoint.zero, to: sview.layer).x, frame.minX + translation, accuracy: 0.01); XCTAssertEqual(swipeList.scroll.scrollOffset.y, 0)
        }
        sview.scrollWheel(with: try wheel(4), at: point)
        for phase in [Int64(1), 2, 3] { sview.scrollWheel(with: try wheel(0, x: -4, y: -20, momentum: phase), at: point) }
        XCTAssertTrue(sview.isRevealOpen); XCTAssertEqual(swipeList.scroll.scrollOffset.y, 0)
    }

    private let frame = CGRect(x: 0, y: 0, width: 380, height: 520)

    func testTheFirstListKeepsASwipeRuleGivenBeforeItsPageExists() throws {
        TestTheme.scaledOnce
        for choice in [nil, "chatlist.list"] {
            var original = LoomUIContext(theme: .light, localize: { $0 })
            original.platform.directPage = choice
            let context = DownloadsContext(), body = try XCTUnwrap(ChatListLoomBody(context: context, environment: LoomUIEnvironment { [original] in original }))
            var narrow = false
            body.allowsSwipe = { !narrow && $0 < 0 }
            body.screen.loadViewIfNeeded(frame)
            XCTAssertNotNil(body.screen.application?.page)
            fill(body, ChatListLoomBench.sampleUsers(4), context)
            let allowed = try XCTUnwrap(body.screen.platformView?.allowsRevealDirection)
            XCTAssertEqual([allowed(-1), allowed(1)], [true, false])
            narrow = true
            XCTAssertFalse(allowed(-1))
        }
    }

    private func fill(_ body: ChatListLoomBody, _ users: [EngineRawPeer], _ context: DownloadsContext) {
        let actions = ChatListRowActions(context: context, openFilterSettings: { _ in }, createTopic: {}, applySharedFolderUpdates: { _ in }, openStory: { _, _, _ in })
        body.preparation.prepare(ChatListLoomBench.entries(ChatListLoomBench.sampleItems(users, base: 1_700_000_000), leadingEntry: .space), width: frame.width, animated: false) { [frame] in makeChatListEntryItem($0, arguments: actions, initialSize: frame.size, groupId: .root, listMode: .plain) }
        body.flush()
    }

    private func makePane() throws -> (DownloadsContext, PeerListPane, LoomScreenController, any LoomPageView, TestWindow) {
        TestTheme.scaledOnce
        let context = DownloadsContext(), host = PeerListPane()
        var original = LoomUIContext(theme: .light, localize: { $0 })
        let page = try XCTUnwrap(LoomScreens.controller("chatlist.pane", environment: LoomUIEnvironment { [original] in original }, state: ["contacts": false, "navigation": .null], native: ["pane": host]) as? LoomScreenController)
        page.loadViewIfNeeded(frame)
        let pane = try XCTUnwrap(page.platformView)
        return (context, host, page, pane, TestWindow.hosting(pane))
    }

    func testStoryMotionAfterSearchKeepsRowsWithHeader() throws {
        let (context, host, page, pane, window) = try makePane()
        defer { withExtendedLifetime(page) { window.close() } }
        let body = try XCTUnwrap(ChatListLoomBody(context: context))
        body.screen.loadViewIfNeeded(frame)
        let view = try XCTUnwrap(body.screen.platformView)
        let pages = LoomSections(frame: frame, count: 2, selected: 0)
        pages.setContent(body.screen.view, at: 0)
        host.listOverlay = LoomHostedControl(pages.view, opacity: true)
        var time = PlatformClock.now
        let driver = StoryRevealDriver(table: body, now: { time })
        var state = PeerListState.initialize(false)
        let users = ChatListLoomBench.sampleUsers(16)
        let story = EngineStorySubscriptions.Item(peer: EnginePeer(users[0]), hasUnseen: true, hasUnseenCloseFriends: false, hasLiveItems: false, hasPending: false, storyCount: 1, unseenCount: 1, lastTimestamp: 0)
        state.stories = EngineStorySubscriptions(accountItem: nil, items: [story], hasMoreToken: nil)
        let args = PeerListActions(context: context, openStory: { _, _, _ in }, storyReveal: driver.model, revealStoriesState: {}, setupFilter: { _ in }, tabsMenuItems: { _, _, _ in [] }, getController: { nil }, navigationBarLeftPosition: { 72 }, contextMenu: { fatalError() }, selectSearchTag: { _ in }, setPeerAsTag: { _ in })
        host.onListInsets = { height, bottom, animated in body.setSpace(height: height, animated: animated); body.setBottomInset(bottom) }
        host.updateState(state, arguments: args, animated: false)
        fill(body, users, context)
        pane.updateNow()
        pages.view.updateNow()
        view.updateNow()
        guard case let .record(rows)? = view.value(of: "rows") else { return XCTFail("Missing chat list rows") }
        XCTAssertEqual(rows["pinned"]?.asList?.count, 3)
        XCTAssertEqual(rows["rest"]?.asList?.count, users.count - 3)
        let id = body.order[1], search = ChatListSearchField(frame: frame), field = host.searchView.searchView
        let bar = try XCTUnwrap(field.layer)
        window.orderFront(nil)
        let display = try XCTUnwrap((pane as? LoomMacPageView)?.display)
        host.presentSearch(LoomHostedControl(search.searchView, opacity: true), animated: true)
        time += 0.3
        _ = display.advance(to: time)
        host.closeSearch(animated: true)
        time += 0.3
        _ = display.advance(to: time)
        pane.updateNow()
        driver.didChange = { [frame] _, _ in withoutLayerActions { host.updateLayout(frame.size) } }
        body.onScrollEvent = { driver.handle(StoryRevealModel.input($0, time: time)) }
        body.onScrolled = { driver.tableDidScroll(to: $0) }
        let origin = field.convert(field.bounds, to: pane).minY
        func check() throws {
            pane.layoutSubtreeIfNeeded()
            CATransaction.flush()
            let row = try XCTUnwrap(view.attachmentLayers(id: id).first)
            let gap = row.convert(row.bounds, to: bar).minY
            XCTAssertEqual(gap + body.revealOffset, 40, accuracy: 0.51)
            XCTAssertEqual(field.convert(field.bounds, to: pane).minY - origin, 75 * driver.model.fraction, accuracy: 0.51)
        }
        try check()
        func pull(_ steps: [CGFloat], interval: Double) throws {
            let target = try XCTUnwrap(view.pageRect(id: body.order[2]))
            for (phase, delta) in [(PlatformScrollPhase.began, CGFloat(0))] + steps.map({ (.active, $0) }) + [(.ended, 0)] {
                time += interval
                let event = try XCTUnwrap((TestWheel.event(delta, phase: phase, timestamp: time) as? NSEvent)?.cgEvent), spot = view.convert(CGPoint(x: target.midX, y: target.midY), to: nil)
                event.location = CGPoint(x: spot.x, y: CGDisplayBounds(CGMainDisplayID()).height - spot.y)
                view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
                try check()
            }
            for _ in 0..<120 where driver.model.isAnimating && driver.model.fraction > 0 {
                time += 1.0 / 120
                driver.tick()
                try check()
            }
        }
        defer { driver.didChange = { _, _ in } }
        try pull([5, 6, 8, 12, -7, -4, 20, 10], interval: 0.05)
        XCTAssertEqual(driver.model.fraction, 1)
        try pull([-6, -5, -9, 4, -6, -10, -10], interval: 0.08)
        XCTAssertEqual(driver.model.fraction, 0)
        try pull([12, 16, 28, 19], interval: 1.0 / 120)
        XCTAssertEqual(driver.model.fraction, 1)
        try pull([-12, -9, 6, -8, -24], interval: 1.0 / 120)
        XCTAssertEqual(driver.model.fraction, 0)
        XCTAssertGreaterThan(body.revealOffset, 0)
    }

    func testSearchCloseCrossfadesHostedResultsAndChats() throws {
        let (context, host, page, root, window) = try makePane()
        defer { withExtendedLifetime(page) { window.close() } }
        let list = LoomSections(frame: frame, count: 1, selected: 0)
        window.orderFront(nil)
        host.listOverlay = LoomHostedControl(list.view, opacity: true)
        root.handle("metrics", [90, 520, 90])
        let results = LoomSections(frame: frame, count: 1, selected: 0)
        context.loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let tabs = try XCTUnwrap(makePeerSearchTabs(context: context, frame: frame, state: "hostsResults") { LoomHostedControl(results.view, opacity: true, motion: true) })
        var time = Date().timeIntervalSince1970
        let display = try XCTUnwrap((root as? LoomMacPageView)?.display)
        page.onEvent = { event, _ in if event == "leaveSearch" { tabs.handle("leave") } }
        tabs.handle("enter", [.null])
        host.presentSearch(LoomHostedControl(tabs.platformView, opacity: true), animated: true)
        func render() {
            _ = display.advance(to: time)
            root.updateNow()
            tabs.platformView.updateNow()
        }
        render()
        time += 0.5
        render()
        let chats = try XCTUnwrap(list.view.layer), panel = try XCTUnwrap(tabs.platformView.layer), rows = try XCTUnwrap(results.view.layer)
        XCTAssertEqual(chats.opacity, 0)
        XCTAssertEqual(panel.opacity * rows.opacity, 1)
        host.closeSearch(animated: true)
        render()
        XCTAssertTrue(list.view.isDescendant(of: root) && results.view.isDescendant(of: root))
        func fade(_ layer: CALayer) -> CAKeyframeAnimation? {
            layer.animationKeys()?.compactMap { layer.animation(forKey: $0) as? CAKeyframeAnimation }.first { $0.keyPath == "opacity" }
        }
        let incoming = try XCTUnwrap(fade(chats)), outgoing = try XCTUnwrap(fade(panel))
        XCTAssertEqual(incoming.beginTime, outgoing.beginTime, accuracy: 0.001)
        XCTAssertEqual(incoming.duration, 0.2, accuracy: 0.001)
        XCTAssertEqual(incoming.duration, outgoing.duration)
        XCTAssertEqual(incoming.keyTimes, outgoing.keyTimes)
        let a = try XCTUnwrap(incoming.values as? [NSNumber]).map(\.doubleValue)
        let b = try XCTUnwrap(outgoing.values as? [NSNumber]).map(\.doubleValue)
        XCTAssertEqual(a.count, b.count)
        XCTAssertTrue(a.first == 0 && b.first == 1 && a.last == 1 && b.last == 0)
        XCTAssertTrue(a.contains { $0 > 0 && $0 < 1 })
        for (list, results) in zip(a, b) { XCTAssertEqual(list + results * Double(rows.opacity), 1, accuracy: 0.001) }
        time += 0.21
        render()
        XCTAssertEqual(chats.opacity, 1)
        XCTAssertEqual(panel.opacity, 0)
        XCTAssertNil(fade(chats))
    }
}
