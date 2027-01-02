import AppKit
import ChatCore
import ChatHistoryModel
import HostedRows
import InputDataUI
import LoomCore
@_spi(LoomBench) import LoomUI
import TelegramTheme
import XCTest
@testable import ChatUI

final class WheelReplay {
    private let view: any LoomPageView, scroll: Element
    private var time = CACurrentMediaTime()

    init(_ view: any LoomPageView, _ scroll: Element) {
        (self.view, self.scroll) = (view, scroll)
        view.setGlideReplayClock { [unowned self] in time }
    }

    func end() { view.setGlideReplayClock(nil) }

    func step() {
        time += 1.0 / 120
        view.stepGlideReplay(1.0 / 120)
    }

    static func event(_ delta: Int32, at point: CGPoint = .zero, phase: Int64 = 0, momentum: Int64 = 0) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
        event.location = .zero
        event.location = CGPoint(x: point.x, y: try XCTUnwrap(NSEvent(cgEvent: event)).locationInWindow.y - point.y)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    func wheel(_ delta: Int32, phase: Int64 = 0, momentum: Int64 = 0) throws {
        view.scrollWheel(with: try Self.event(delta, phase: phase, momentum: momentum), scrolling: scroll)
        step()
    }
}

extension ChatHistoryMediaModeTests {
    func testCommentCountUpdateKeepsTheBottomBounceInProgress() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let size = CGSize(width: 460, height: 400), window = UITestBootstrap.window(size: size, deferred: false)
        defer { window.close() }
        let (model, host) = try UITestBootstrap.historyHost(context, in: window, size: size), view = host.list.view
        let interaction = ChatInteraction(chatLocation: .peer(commentedChannelId), context: context, mode: .history)
        func row(_ id: Int32, comments: Int32 = 5) throws -> ChatCompactTextItem {
            let item = try XCTUnwrap(ChatCompactTextItem(size, entry: makeChannelPostEntry(id: id, hasThread: true, commentCount: comments), interaction: interaction, presentation: theme, channelCommentButton: true))
            _ = item.makeSize(size.width)
            return item
        }
        let rows = try (1 ... 12).reversed().map { try row(Int32($0)) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        let scroll = try XCTUnwrap(host.list.scrollElement)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 0.5)

        let replay = WheelReplay(view, scroll)
        defer { replay.end() }
        try replay.wheel(0, phase: 1)
        for _ in 0 ..< 8 { try replay.wheel(-62, phase: 2) }
        try replay.wheel(0, phase: 4)
        for _ in 0 ..< 7 { replay.step() }
        let stretch = view.overscroll(of: scroll)
        XCTAssertGreaterThan(stretch, 15)
        XCTAssertTrue(model.liveScrolling)

        let updated = try row(12, comments: 18)
        XCTAssertEqual(updated.height, rows[0].height)
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(0, updated)]))
        XCTAssertTrue(model.item(at: 0) === updated)
        XCTAssertEqual(view.overscroll(of: scroll), stretch, accuracy: 0.5)
        for _ in 0 ..< 120 { replay.step() }
        XCTAssertEqual(view.overscroll(of: scroll), 0, accuracy: 0.5)
        XCTAssertFalse(model.liveScrolling)
        XCTAssertTrue(model.positionBridge.isPinned)
    }

    func testAShortChatStaysPulledWhileTheFingersRest() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount(), size = CGSize(width: 460, height: 400)
        let window = UITestBootstrap.window(size: size, deferred: false)
        defer { window.close() }
        let (model, host) = try UITestBootstrap.historyHost(context, in: window, size: size)
        let page = host.list.root, view = try XCTUnwrap(page as? NSView), live = host.list.onLiveScroll
        page.updateNow()
        var told: [Bool] = []
        host.list.onLiveScroll = { told.append($0); live?($0) }
        for (phase, delta, rest) in [(1, 0, 0.01), (2, 30, 0.01), (2, 30, 0.4), (2, 0, 0.4), (4, 0, 0.01)] {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase))
            event.location = CGPoint(x: 200, y: NSScreen.screens[0].frame.height - 200)
            view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: rest))
            page.updateNow()
            if phase == 2 {
                XCTAssertEqual(told, [true])
                XCTAssertTrue(model.liveScrolling)
            }
        }
        for _ in 0 ..< 60 where told.count < 2 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
            page.updateNow()
        }
        XCTAssertEqual(told, [true, false])
        XCTAssertFalse(model.liveScrolling)
    }

    func testAPageArrivingWhileAFlickBouncesAtTheTopKeepsTheMessagesInPlace() throws {
        let chat = try openAnna(in: UITestBootstrap.environment()), oldest = try XCTUnwrap(chat.ids.first)
        let view = try XCTUnwrap(chat.list as? any LoomPageView), scroll = try XCTUnwrap(view.firstScroll())
        let replay = WheelReplay(view, scroll)
        defer { replay.end() }
        try replay.wheel(0, phase: 1)
        for _ in 0 ..< 6 { try replay.wheel(500, phase: 2) }
        try replay.wheel(0, phase: 4)
        try replay.wheel(400, momentum: 1)
        let stretch = view.overscroll(of: scroll), top = chat.top(oldest)
        XCTAssertLessThan(stretch, -20)
        XCTAssertTrue(chat.reach { chat.ids[0] < oldest })
        XCTAssertEqual(chat.top(oldest), top, accuracy: 1)
        for _ in 0 ..< 240 { replay.step() }
        XCTAssertEqual(chat.top(oldest), top, accuracy: 1 - stretch)
    }
}
