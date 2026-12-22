import AppKit
import ChatDrawnRows
import ChatHistoryModel
import InputDataUI
import InputTextView
import InputView
import LoomAppKit
@_spi(LoomTools) import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatUI

private final class PointerWindow: Window {
    var pointer = NSPoint.zero
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
}

private final class NoForward: ChatHistoryForwardMessagesObject {
    func chatHistoryPerform(to peerIds: [PeerId], threadId: Int64?) -> Signal<Never, String> { .complete() }
    func possibilityPerformTo(_ peer: Peer) -> Bool { false }
}
extension ChatHistoryMediaModeTests {
    private struct Mouse {
        let send: (NSEvent.EventType, CGPoint) throws -> Void
        let point: (Int) -> CGPoint
        let beside: CGPoint
        let highlighted: () -> [NSRange]
        let replaceRow: () throws -> Void
    }

    private func withHistory(_ text: String, links: [(String, String)], quote: String? = nil, _ body: (Mouse) throws -> Void) throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            installChatHistoryTestHooks(inAppLink: { PreviewInAppLink() }, externalLink: { PreviewInAppLink(link: $0) }, forwardObject: { NoForward() })
            interaction.update { $0.updatingHeader { $0.peer = peer } }
            let frame = CGRect(x: 0, y: 0, width: 460, height: 400)
            let window = PointerWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            context.playbackWindow = window
            let presenter = LoomAppMenuHooks.customPresenter
            LoomAppMenuHooks.customPresenter = { _, _ in true }
            defer { LoomAppMenuHooks.customPresenter = presenter; selectManager.removeAll(); context.playbackWindow = nil; window.close() }
            let model = try ChatLoomHistoryModel(frame: XCTUnwrap(window.contentView).bounds)
            let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: interaction.context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
            window.contentView?.addSubview(model.container)
            var entities = links.map { label, url -> MessageTextEntity in
                let range = (text as NSString).range(of: label)
                return MessageTextEntity(range: range.location ..< NSMaxRange(range), type: .TextUrl(url: url))
            }
            if let quote {
                let range = (text as NSString).range(of: quote)
                entities.append(MessageTextEntity(range: range.location ..< NSMaxRange(range), type: .BlockQuote(isCollapsed: false)))
            }
            let message = plainTextMessage(chat: peer, text: text).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: entities)])
            func makeItem() throws -> ChatCompactTextItem { try XCTUnwrap(ChatCompactTextItem(frame.size, entry: cardEntry(message), interaction: interaction, presentation: theme, channelCommentButton: false)) }
            var item = try makeItem()
            _ = item.makeSize(frame.width)
            model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, item)], updated: [], state: .down(false)))
            let view = try XCTUnwrap(host.list.loomView)
            view.updateNow()
            let selection = ChatSelectText(source: host)
            selection.initializeHandlers(for: window, chatInteraction: interaction)
            defer { selection.removeHandlers(for: window) }
            let target = try XCTUnwrap(host.list.drawnTarget(for: item))
            let rect = target.rootRect(try XCTUnwrap(target.selectables.first).frame)
            let mouse = Mouse(send: { type, point in
                window.pointer = point
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            }, point: { line in
                view.convert(CGPoint(x: rect.minX + 8, y: rect.minY + 8 + CGFloat(line) * rect.height / (quote == nil ? 3 : 2)), to: nil)
            }, beside: view.convert(CGPoint(x: frame.width - 6, y: rect.midY), to: nil), highlighted: {
                host.list.drawnTarget(for: item)?.selectables.filter { $0.layout.hasSelectText }.map { $0.layout.selectedRange.range } ?? []
            }, replaceRow: {
                item = try makeItem()
                _ = item.makeSize(frame.width)
                model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(0, item)], state: .down(false)))
                view.updateNow()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            })
            try body(mouse)
        }
    }

    func testMenuLinkHighlightFollowsTheNextClick() throws {
        let text = "firstlink\nplain words\nsecondlink"
        func range(_ part: String) -> NSRange { (text as NSString).range(of: part) }
        try withHistory(text, links: [("firstlink", "https://example.org/1"), ("secondlink", "https://example.org/2")]) { mouse in
            try mouse.send(.rightMouseDown, mouse.point(0))
            XCTAssertEqual(mouse.highlighted(), [range("firstlink")])

            try mouse.send(.rightMouseDown, mouse.point(2))
            XCTAssertEqual(mouse.highlighted(), [range("secondlink")])

            try mouse.send(.rightMouseDown, mouse.point(1))
            XCTAssertEqual(mouse.highlighted(), [])

            for point in [mouse.point(1), mouse.beside] {
                try mouse.send(.rightMouseDown, mouse.point(0))
                XCTAssertEqual(mouse.highlighted(), [range("firstlink")])
                try mouse.send(.leftMouseDown, point)
                try mouse.send(.leftMouseUp, point)
                XCTAssertEqual(mouse.highlighted(), [])
                XCTAssertTrue(selectManager.isEmpty)
            }
        }
    }

    func testPlainClickDropsADraggedSelection() throws {
        let text = "firstlink\nplain words\nsecondlink"
        try withHistory(text, links: [("firstlink", "https://example.org/1"), ("secondlink", "https://example.org/2")]) { mouse in
            for menuFirst in [false, true] {
                for point in [mouse.point(1), mouse.beside] {
                    if menuFirst { try mouse.send(.rightMouseDown, mouse.point(0)) }
                    let start = mouse.point(1), end = CGPoint(x: start.x + 40, y: start.y)
                    try mouse.send(.leftMouseDown, start)
                    try mouse.send(.leftMouseDragged, CGPoint(x: start.x + 20, y: start.y))
                    try mouse.send(.leftMouseDragged, end)
                    try mouse.send(.leftMouseUp, end)
                    XCTAssertEqual(mouse.highlighted().count, 1)
                    try mouse.send(.rightMouseDown, CGPoint(x: start.x + 10, y: start.y))
                    XCTAssertEqual(mouse.highlighted().count, 1)
                    try mouse.send(.leftMouseDown, point)
                    try mouse.send(.leftMouseUp, point)
                    XCTAssertEqual(mouse.highlighted(), [])
                }
            }
        }
    }

    func testClickDropsTheHighlightOfAReplacedQuotePost() throws {
        try withHistory("firstlink\nsecondlink\nquoted words", links: [("firstlink", "https://example.org/1"), ("secondlink", "https://example.org/2")], quote: "quoted words") { mouse in
            for replacements in 0 ... 2 {
                for point in [mouse.point(1), mouse.beside] {
                    try mouse.send(.rightMouseDown, mouse.point(0))
                    XCTAssertEqual(mouse.highlighted().count, 1)
                    for _ in 0 ..< replacements { try mouse.replaceRow() }
                    XCTAssertEqual(mouse.highlighted().count, 1, "the new row keeps the highlight")
                    try mouse.send(.leftMouseDown, point)
                    try mouse.send(.leftMouseUp, point)
                    XCTAssertEqual(mouse.highlighted(), [], "\(replacements)")
                }
                try mouse.send(.rightMouseDown, mouse.point(0))
                for _ in 0 ..< replacements { try mouse.replaceRow() }
                try mouse.send(.rightMouseDown, mouse.point(1))
                XCTAssertEqual(mouse.highlighted(), [NSRange(location: 10, length: 10)], "\(replacements)")
                selectManager.removeAll()
            }
        }
    }
}
