import AppKit
import ChatHistoryModel
import FoundationUtils
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private struct Headers {
        let window: NSWindow
        let host: ChatLoomHistoryListHost
        let dates: [ChatLoomHistoryDateItem]
        let topic: ChatLoomHistoryTopicItem
        var view: LoomView { host.list.view }
        var overlay: LoomView? { window.contentView?.subviews.compactMap { $0 as? LoomView }.first { $0 !== host.list.view && $0.passesThroughNonInteractive } }

        func key(_ item: HostedRowItem) -> String { String(host.list.key(for: item)) }

        func scroll(to offset: CGFloat) throws {
            let scroll = try XCTUnwrap(host.list.scrollElement)
            view.scroll(scroll, by: offset - scroll.scrollOffset.y)
            view.updateNow()
            overlay?.updateNow()
        }
    }

    private func headers(size: NSSize = NSSize(width: 460, height: 300)) throws -> Headers {
        applyMacEnglishStrings()
        TelegramUtilsHooks.install(.init(isLite: { _ in false }))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let group = try resizeConversation(id: 773, title: "Headers")
        let model = try ChatLoomHistoryModel(frame: XCTUnwrap(window.contentView).bounds)
        let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: group.interaction.context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
        window.contentView?.addSubview(model.container)
        let presentation = theme.new()
        func message(_ id: Int32) throws -> HostedRowItem {
            let message = group.message(id, incoming: id % 3 != 0, text: "History message \(id) with text that wraps in a narrow window")
            let type: ChatItemType = id % 3 == 1 ? .Short(rank: nil, rankType: .none, header: .normal) : .Full(rank: nil, rankType: .none, header: .normal)
            let item = try XCTUnwrap(ChatCompactTextItem(size, entry: .MessageEntry(message, message.index, false, .bubble, type, nil, .init()), interaction: group.interaction, presentation: presentation, channelCommentButton: false))
            _ = item.makeSize(size.width)
            return item
        }
        func date(_ id: Int32, at timestamp: Int32) throws -> ChatLoomHistoryDateItem {
            let index = MessageIndex(id: MessageId(peerId: group.interaction.peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp)
            return try XCTUnwrap(ChatLoomHistorySeparatorItem.make(NSSize(width: size.width, height: 30), entry: .DateEntry(index, .bubble, presentation, ChatHistoryEntryData()), interaction: group.interaction, presentation: presentation) as? ChatLoomHistoryDateItem)
        }
        let topicEntry = ChatHistoryEntry.topicSeparator(.absoluteLowerBound(), .topic(17, .init(title: "Design Review", icon: nil, iconColor: 0, isClosed: false)), .bubble, .init(nil, .init(monoforumState: .horizontal)))
        let topic = try XCTUnwrap(ChatLoomHistorySeparatorItem.make(size, entry: topicEntry, interaction: group.interaction, presentation: presentation) as? ChatLoomHistoryTopicItem)
        let older = try date(100, at: 1_800_000_000), newer = try date(200, at: 1_800_200_000)
        let oldestFirst: [HostedRowItem] = try [older, topic] + (1 ... 15).map(message) + [newer] + (16 ... 40).map(message)
        host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: oldestFirst.reversed().enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        host.list.view.updateNow()
        return Headers(window: window, host: host, dates: [older, newer], topic: topic)
    }

    func testHeadersFloatAboveTheHistoryAndHideOnlyTheirOwnRows() throws {
        let headers = try headers()
        defer { headers.window.close() }
        let list = headers.host.list, scroll = try XCTUnwrap(list.scrollElement)
        XCTAssertGreaterThan(scroll.maxScrollOffset, 600)

        try headers.scroll(to: 200)
        let overlay = try XCTUnwrap(headers.overlay)
        XCTAssertEqual(overlay.frame, headers.view.frame)
        XCTAssertEqual(list.floatingSeparators, [list.key(for: headers.dates[0]), list.key(for: headers.topic)])
        XCTAssertNotNil(overlay.element(id: "near:" + headers.key(headers.dates[0])))
        XCTAssertNotNil(overlay.element(id: "topic-press"))
        XCTAssertNil(overlay.element(id: "topic-line"))
        XCTAssertNil(overlay.hitTest(NSPoint(x: 10, y: 10)))

        try headers.scroll(to: scroll.maxScrollOffset)
        XCTAssertTrue(list.floatingSeparators.contains(list.key(for: headers.dates[1])))
        XCTAssertFalse(list.floatingSeparators.contains(list.key(for: headers.dates[0])))

        try headers.scroll(to: 0)
        XCTAssertFalse(list.floatingSeparators.contains(list.key(for: headers.dates[1])))
    }

    func testHeadersFollowTheViewportSizeAndTheBannerInset() throws {
        let headers = try headers()
        defer { headers.window.close() }
        try headers.scroll(to: 200)
        let overlay = try XCTUnwrap(headers.overlay)
        let id = "near:" + headers.key(headers.dates[0])
        func frame() throws -> CGRect {
            headers.view.updateNow()
            overlay.updateNow()
            return overlay.rect(of: try XCTUnwrap(overlay.element(id: id)))
        }
        let before = try frame()
        headers.host.headers.setLine(40)
        XCTAssertEqual(try frame().minY - before.minY, 40, accuracy: 1)
        headers.view.setFrameSize(NSSize(width: 600, height: 300))
        XCTAssertEqual(overlay.frame.width, 600)
        XCTAssertEqual(try frame().midX - before.midX, 70, accuracy: 1)
    }
    func testSenderPhotosRestAtTheirLastMessageAndStayAboveTheInput() throws {
        let headers = try headers()
        defer { headers.window.close() }
        let list = headers.host.list, photos = headers.host.photos
        photos.isEnabled = true
        try headers.scroll(to: 200)
        let overlay = try XCTUnwrap(photos.screen?.view)
        XCTAssertEqual(overlay.frame, headers.view.frame)

        struct Photo {
            let element: Element
            let frame: CGRect
            let rowTop: CGFloat
            let rowBottom: CGFloat
            let gap: CGFloat
        }
        func shown() throws -> [Int: Photo] {
            overlay.updateNow()
            let rows = try XCTUnwrap(list.historyRows)
            var result: [Int: Photo] = [:]
            for case let .record(photo) in overlay.runtime.value(of: "photos")?.asList ?? [] {
                let first = try XCTUnwrap(photo["first"]?.asInt), last = try XCTUnwrap(photo["last"]?.asInt)
                let element = try XCTUnwrap(overlay.element(id: "photo:" + (photo["id"]?.asString ?? "")))
                func index(_ key: Int) throws -> Int { try XCTUnwrap(list.lastList.firstIndex { list.key(for: $0) == key }) }
                let start = try index(first), end = try index(last), row = try XCTUnwrap(list.lastList[end] as? any ChatFloatingAvatarRow)
                XCTAssertEqual(start, end + 1)
                result[last] = Photo(element: element, frame: overlay.rect(of: element), rowTop: rows.top(newest: start), rowBottom: rows.top(newest: end) + rows.height(newest: end),
                                     gap: row.bubbleGapDelta + ChatHistoryMetrics.bubbleRowMargins / 2 + ChatHistoryMetrics.current.avatarLift)
            }
            return result
        }
        func check(_ shown: [Int: Photo], line: CGFloat) {
            for photo in shown.values {
                let lowest = max(photo.rowTop + 3 + photo.frame.height, line)
                XCTAssertEqual(photo.frame.maxY, min(photo.rowBottom - photo.gap, lowest), accuracy: 0.51)
            }
        }

        let before = try shown()
        XCTAssertGreaterThan(before.count, 2)
        check(before, line: 300)
        let resting = try XCTUnwrap(before.first { $0.value.frame.minY > 90 && $0.value.rowBottom < 240 })
        try headers.scroll(to: 260)
        let after = try shown(), moved = try XCTUnwrap(after[resting.key])
        check(after, line: 300)
        XCTAssertTrue(moved.element === resting.value.element)
        XCTAssertEqual(moved.frame.minY, resting.value.frame.minY - 60, accuracy: 0.51)

        photos.setInset(80, animated: false)
        let lifted = try shown()
        check(lifted, line: 220)
        XCTAssertTrue(lifted.values.contains { $0.rowBottom - $0.gap > 220.5 && abs($0.frame.maxY - 220) < 0.51 })

        let center = NSPoint(x: moved.frame.midX, y: moved.frame.midY)
        func hit(_ point: NSPoint) -> NSView? { overlay.hitTest(overlay.convert(point, to: overlay.superview)) }
        XCTAssertTrue(hit(center) === overlay)
        XCTAssertNil(hit(NSPoint(x: 300, y: center.y)))
        let screen = headers.window.convertPoint(toScreen: overlay.convert(center, to: nil))
        let button = try XCTUnwrap(overlay.accessibilityHitTest(screen) as? NSAccessibilityProtocol)
        XCTAssertEqual(button.accessibilityLabel(), "Alice")
        XCTAssertEqual(button.accessibilityRole(), .button)
    }
}
