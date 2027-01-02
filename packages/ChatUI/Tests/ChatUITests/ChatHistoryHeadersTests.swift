import ChatHistoryModel
import Foundation
import FoundationUtils
import HostedRows
import InputDataUI
import LoomCore
@testable import LoomUI
import TelegramCore
import TelegramTheme
import TelegramUtils
import XCTest
@testable import ChatUI
#if canImport(AppKit)
import AppKit
#endif

extension ChatHistoryMediaModeTests {
    private struct Headers {
        let window: TestWindow
        let host: ChatLoomHistoryListHost
        let overlay: any LoomPageView
        let dates: [ChatLoomHistoryDateItem]
        let topic: ChatLoomHistoryTopicItem
        let message: (Int32) throws -> HostedRowItem
        var view: any LoomPageView { host.list.view }

        func key(_ item: HostedRowItem) -> String { String(host.list.key(for: item)) }

        func scroll(to offset: CGFloat) throws {
            view.scrollRows(in: host.list.scope, to: offset, animated: false)
            view.updateNow()
            overlay.updateNow()
            window.showChanges()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    private func headers(size: NSSize = NSSize(width: 460, height: 300), photos: Bool = false) throws -> Headers {
        applyMacEnglishStrings()
        let window = UITestBootstrap.window(size: size, deferred: false)
        let group = try resizeConversation(id: 773, title: "Headers")
        let (model, host) = try UITestBootstrap.historyHost(group.interaction.context, in: window, size: size)
        let overlay = try host.pinsInScene()
        let presentation = theme.new()
        func message(_ id: Int32) throws -> HostedRowItem {
            let message = group.message(id, incoming: id % 3 != 0, text: "History message \(id) with text that wraps in a narrow window")
            let type: ChatItemType = id % 3 == 1 ? .Short(rank: nil, rankType: .none, header: .normal) : .Full(rank: nil, rankType: .none, header: .normal)
            let item = try XCTUnwrap(ChatCompactTextItem(size, entry: .MessageEntry(message, message.index, false, .bubble, type, nil, .init()), interaction: group.interaction, presentation: presentation, channelCommentButton: false))
            _ = item.makeSize(size.width)
            return item
        }
        func date(_ id: Int32, at timestamp: Int32) throws -> ChatLoomHistoryDateItem {
            let index = EngineMessage.Index(id: EngineMessage.Id(peerId: group.interaction.peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp)
            return try XCTUnwrap(ChatLoomHistorySeparatorItem.make(NSSize(width: size.width, height: 30), entry: .DateEntry(index, .bubble, presentation, ChatHistoryEntryData()), interaction: group.interaction, presentation: presentation) as? ChatLoomHistoryDateItem)
        }
        let topicEntry = ChatHistoryEntry.topicSeparator(.absoluteLowerBound(), .topic(17, .init(title: "Design Review", icon: nil, iconColor: 0, isClosed: false)), .bubble, .init(nil, .init(monoforumState: .horizontal)))
        let topic = try XCTUnwrap(ChatLoomHistorySeparatorItem.make(size, entry: topicEntry, interaction: group.interaction, presentation: presentation) as? ChatLoomHistoryTopicItem)
        let older = try date(100, at: 1_800_000_000), newer = try date(200, at: 1_800_200_000)
        let oldestFirst: [HostedRowItem] = try [older, topic] + (1 ... 15).map(message) + [newer] + (16 ... 40).map(message)
        host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: oldestFirst.reversed().enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        host.list.view.updateNow()
        addTeardownBlock { window.close() }
        host.pins.photos.isEnabled = photos
        let headers = Headers(window: window, host: host, overlay: overlay, dates: [older, newer], topic: topic, message: message)
        try headers.scroll(to: 200)
        return headers
    }

    func testHeadersFloatAboveTheHistoryAndHideOnlyTheirOwnRows() throws {
        let headers = try headers()
        let list = headers.host.list, scroll = try XCTUnwrap(headers.view.scrollView(list.scope))
        XCTAssertGreaterThan(scroll.maxScrollOffset, 600)

        let overlay = headers.overlay; headers.view.scrollRows(in: list.scope, to: scroll.scrollOffset.y + 2, animated: false); overlay.updateNow()
        XCTAssertEqual(list.floatingSeparators, [list.key(for: headers.dates[0]), list.key(for: headers.topic)])
        XCTAssertNotNil(overlay.element(withId: "near:" + headers.key(headers.dates[0])))
        XCTAssertNotNil(overlay.element(withId: "topic-press"))
        XCTAssertNil(overlay.element(withId: "topic-line"))
        XCTAssertNil(overlay.hitTest(NSPoint(x: 10, y: 10)))

        try headers.scroll(to: scroll.maxScrollOffset)
        XCTAssertTrue(list.floatingSeparators.contains(list.key(for: headers.dates[1])))
        XCTAssertFalse(list.floatingSeparators.contains(list.key(for: headers.dates[0])))

        try headers.scroll(to: 0)
        XCTAssertFalse(list.floatingSeparators.contains(list.key(for: headers.dates[1])))
    }

    func testHeadersFollowTheViewportSizeAndTheBannerInset() throws {
        let headers = try headers()
        let overlay = headers.overlay
        let id = "near:" + headers.key(headers.dates[0])
        func frame() throws -> CGRect {
            headers.view.updateNow()
            overlay.updateNow()
            return overlay.rect(of: try XCTUnwrap(overlay.element(withId: id)))
        }
        let before = try frame()
        overlay.runtime.set("headerLine", 40)
        XCTAssertEqual(try frame().minY - before.minY, 40, accuracy: 1)
        headers.view.setFrameSize(NSSize(width: 600, height: 300))
        overlay.setFrameSize(NSSize(width: 600, height: 300))
        overlay.runtime.set("s", ["w": 600, "h": 300])
        XCTAssertEqual(try frame().midX - before.midX, 70, accuracy: 1)
    }

    func testAProtectedChatKeepsWhatFloatsOverItOutOfCaptures() throws {
        let headers = try headers()
        for isProtected in [true, false] {
            headers.host.pins.protect(isProtected)
            for id in ["screen.pins", "screen.empty"] { XCTAssertEqual(headers.overlay.visualStyle(ofElement: id)?.preventsCapture, isProtected, id) }
        }
    }

    func testAPressOnAFloatingDateOrPhotoCountsAsAPressOnTheHistory() throws {
        let headers = try headers(photos: true), overlay = headers.overlay, pins = headers.host.pins
        try headers.scroll(to: XCTUnwrap(headers.view.pageScroll).scrollOffset.y + 2)
        overlay.updateNow()
        for prefix in ["topic-press", "photo:"] {
            let shown = overlay.elements(where: { $0.style.id.hasPrefix(prefix) && sequence(first: $0, next: \.parent).contains { $0.style.id == "screen.pins" } }).compactMap { overlay.pageRect(id: $0.style.id) }
            let frame = try XCTUnwrap(shown.first { overlay.bounds.contains(CGPoint(x: $0.midX, y: $0.midY)) }, prefix)
            XCTAssertTrue(pins.owns(overlay, at: overlay.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)), prefix)
        }
        XCTAssertFalse(pins.owns(overlay, at: overlay.convert(CGPoint(x: 10, y: 10), to: nil)))
        XCTAssertFalse(pins.owns(headers.view, at: .zero))
    }

    func testSenderPhotosStayAndAppearAtOnceWhenOlderMessagesLoad() throws {
        let headers = try headers(photos: true)
        let overlay = headers.overlay
        func shown() throws -> [Int: Element] {
            overlay.updateNow()
            var result: [Int: Element] = [:]
            for case let .record(photo) in overlay.runtime.value(of: "senderPhotos")?.asList ?? [] {
                result[try XCTUnwrap(photo["last"]?.asInt)] = try XCTUnwrap(overlay.element(withId: "photo:" + (photo["id"]?.asString ?? "")))
            }
            return result
        }
        func assertNothingFades() throws {
            #if canImport(AppKit)
            func fading(_ layer: CALayer) -> Bool {
                layer.animation(forKey: "appear") != nil || layer.animation(forKey: "appearOpacity") != nil || layer.animation(forKey: "retire") != nil || (layer.sublayers ?? []).contains(where: fading)
            }
            XCTAssertFalse(fading(try XCTUnwrap(overlay.layer)))
            #endif
        }
        let before = try shown()
        XCTAssertGreaterThan(before.count, 2)
        try assertNothingFades()

        let model = headers.host.model, count = model.list.count, height = model.listHeight
        let older = try (0 ..< 30).map { (count + $0, try headers.message(Int32(1000 + $0))) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: older, updated: [], state: .none(liveUpdate: false)))
        XCTAssertEqual(model.list.count, count + 30)
        XCTAssertEqual(try XCTUnwrap(headers.view.pageScroll).scrollOffset.y, 200 + model.listHeight - height, accuracy: 0.51)
        let after = try shown()
        try assertNothingFades()
        for (key, element) in before {
            let current = try XCTUnwrap(after[key])
            if let photo = element.renderObject as? LoomRowReference {
                XCTAssertEqual((current.renderObject as? LoomRowReference)?.handle.last, photo.handle.last, "the photo of row \(key) was built again")
            } else {
                XCTAssertTrue(current === element, "the photo of row \(key) was built again")
            }
        }

        for _ in 0 ..< 12 {
            try headers.scroll(to: max(0, try XCTUnwrap(headers.view.pageScroll).scrollOffset.y - 60))
            try assertNothingFades()
        }
        applyChatTokens(["historyWideWidth": 700])
        defer { applyChatTokens(nil) }
        for (width, senders) in [(1000, 2), (460, 1)] {
            headers.view.setFrameSize(NSSize(width: CGFloat(width), height: 300))
            let authors = (overlay.runtime.value(of: "senderRuns")?.asList ?? []).compactMap { if case let .record(run) = $0, case let .record(row)? = run["row"] { row["author"]?.asString } else { nil } }
            XCTAssertEqual(Set(authors).count, senders, "chat \(width) points wide")
        }
    }

    func testSenderPhotosRestAtTheirLastMessageAndStayAboveTheInput() throws {
        let headers = try headers(photos: true)
        let list = headers.host.list, overlay = headers.overlay

        struct Photo {
            let element: Element
            let frame: CGRect
            let rowTop: CGFloat
            let rowBottom: CGFloat
            let gap: CGFloat
        }
        func shown() throws -> [Int: Photo] {
            overlay.updateNow()
            let model = headers.host.model, bottom = model.listHeight - (try XCTUnwrap(headers.view.scrollView(list.scope))).scrollOffset.y
            var result: [Int: Photo] = [:]
            for case let .record(photo) in overlay.runtime.value(of: "senderPhotos")?.asList ?? [] {
                let first = try XCTUnwrap(photo["first"]?.asInt), last = try XCTUnwrap(photo["last"]?.asInt)
                let element = try XCTUnwrap(overlay.element(withId: "photo:" + (photo["id"]?.asString ?? "")))
                func index(_ key: Int) throws -> Int { try XCTUnwrap(list.lastList.firstIndex { list.key(for: $0) == key }) }
                let start = try index(first), end = try index(last), row = try XCTUnwrap(list.lastList[end] as? any ChatFloatingAvatarRow)
                XCTAssertEqual(start, end + 1)
                result[last] = Photo(element: element, frame: overlay.rect(of: element), rowTop: bottom - model.rectOf(index: start).maxY, rowBottom: bottom - model.rectOf(index: end).minY,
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
        if let photo = resting.value.element.renderObject as? LoomRowReference {
            XCTAssertEqual((moved.element.renderObject as? LoomRowReference)?.handle.last, photo.handle.last)
        } else {
            XCTAssertTrue(moved.element === resting.value.element)
        }
        XCTAssertEqual(moved.frame.minY, resting.value.frame.minY - 60, accuracy: 0.51)

        headers.host.pins.move(animated: false) {
            overlay.runtime.set("photoRise", 80)
            overlay.updateNow()
        }
        let lifted = try shown()
        check(lifted, line: 220)
        XCTAssertTrue(lifted.values.contains { $0.rowBottom - $0.gap > 220.5 && abs($0.frame.maxY - 220) < 0.51 })

        let center = NSPoint(x: moved.frame.midX, y: moved.frame.midY)
        func hit(_ point: NSPoint) -> LoomPlatformView? { overlay.hitTest(overlay.convert(point, to: overlay.superview)) }
        XCTAssertTrue(hit(center) === overlay)
        XCTAssertNil(hit(NSPoint(x: 300, y: center.y)))
        #if canImport(AppKit)
        let screen = headers.window.convertPoint(toScreen: overlay.convert(center, to: nil))
        let button = try XCTUnwrap(overlay.accessibilityHitTest(screen) as? NSAccessibilityProtocol)
        XCTAssertEqual(button.accessibilityLabel(), "Alice")
        XCTAssertEqual(button.accessibilityRole(), .button)
        #else
        var labels: [String] = []
        moved.element.forEachDescendant { labels.append($0.style.accessibilityLabel) }
        XCTAssertTrue(([moved.element.style.accessibilityLabel] + labels).contains("Alice"), "\(labels)")
        #endif
    }
}
