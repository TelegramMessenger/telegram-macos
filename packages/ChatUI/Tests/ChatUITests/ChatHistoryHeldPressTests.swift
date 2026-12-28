import ChatHistoryModel
import Foundation
import InputDataUI
import LoomUI
import TelegramTheme
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testAHeldButtonOutlivesEveryUpdateButTheRemovalOfItsMessage() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let frame = CGRect(x: 0, y: 0, width: 460, height: 400)
            func row(_ id: Int32, _ text: String, button: Bool = false) throws -> ChatCompactTextItem {
                let message = plainTextMessage(chat: peer, id: id, text: text).withUpdatedAttributes(button ? [resizeMarkup(actionTitle: "Details", inline: true)] : [])
                let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: bubbleTestEntry(message, isRead: false), interaction: interaction, presentation: theme, channelCommentButton: false))
                _ = item.makeSize(frame.width)
                return item
            }
            enum Update: CaseIterable { case olderMessage, sameMessage, removal }
            for update in Update.allCases {
                let window = UITestBootstrap.window(size: frame.size, deferred: false)
                defer { window.close() }
                let model = ChatLoomHistoryModel(frame: frame)
                let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: interaction.context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
                window.mount(model.container)
                let item = try row(2, "Choose one", button: true)
                model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, item)], updated: [], state: .down(false)))
                let view = try XCTUnwrap(host.list.loomView)
                view.updateNow()
                let button = try XCTUnwrap(host.list.drawnPressable(key: host.list.key(for: item), id: "mk0_1")), rect = view.rect(of: button)
                let point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
                var calls = 0
                interaction.requestMessageActionCallback = { _, _, _ in calls += 1 }
                _ = host.list.handleNative(window.mouseEvent(.mouseDown, at: point))
                switch update {
                case .olderMessage: model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(1, try row(1, "An older message"))], updated: []))
                case .sameMessage: model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(0, try row(2, "Choose one", button: true))]))
                case .removal: model.merge(with: ChatHistoryTransition(deleted: [0], inserted: [], updated: []))
                }
                view.updateNow()
                _ = host.list.handleNative(window.mouseEvent(.mouseUp, at: point))
                XCTAssertEqual(calls, update == .removal ? 0 : 1, "\(update)")
            }
        }
    }

    func testAPlaceInTheHistoryBelongsToTheMessageShownThere() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let frame = CGRect(x: 0, y: 0, width: 460, height: 400), window = UITestBootstrap.window(size: frame.size, deferred: false)
            defer { window.close() }
            let model = ChatLoomHistoryModel(frame: frame)
            let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: interaction.context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
            window.mount(model.container)
            let items = try (1 ... Int32(60)).reversed().map { id in
                let entry = bubbleTestEntry(plainTextMessage(chat: peer, id: id, text: "Message \(id)"), isRead: false)
                let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: entry, interaction: interaction, presentation: theme, channelCommentButton: false))
                _ = item.makeSize(frame.width)
                return item
            }
            model.merge(with: ChatHistoryTransition(deleted: [], inserted: items.enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
            let view = try XCTUnwrap(host.list.loomView)
            for deleted in [[], [0]] {
                if !deleted.isEmpty { model.merge(with: ChatHistoryTransition(deleted: deleted, inserted: [], updated: [])) }
                view.updateNow()
                let places = items.compactMap { item in host.list.drawnTarget(for: item).map { (item, CGPoint(x: $0.row.midX, y: $0.row.midY)) } }.filter { view.bounds.contains($0.1) }
                XCTAssertTrue(places.count > 3 && places.count < 30 && places.first?.0 === items[deleted.count], "\(places.count)")
                for (item, point) in places { XCTAssertTrue(host.list.drawnTarget(atRoot: point)?.item === item) }
            }
        }
    }
}
