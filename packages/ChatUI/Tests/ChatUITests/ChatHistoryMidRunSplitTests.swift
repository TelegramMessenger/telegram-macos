import Foundation
import XCTest
import ChatCompactRows
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import FoundationUtils; import Colors
@testable import ChatUI

// Needs the row pins of LoomDesktop's surface (rowPinRows reports the photos); moved here as it was.
extension ChatHistoryMediaModeTests {
    func testMidRunSplitKeepsThePhotoWithTheNewestPartAndMovesItWithItsRows() throws {
        UITestBootstrap.install()
        let groupId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(7001))
        let alice = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(501)), firstName: "Alice")
        let group = makeChatTestChannel(id: groupId, title: "Group", info: .group(.init(flags: [])))
        let context = try sharedCardAccount()
        let frame = CGRect(x: 0, y: 0, width: 460, height: 500)
        let window = UITestBootstrap.window(size: frame.size, deferred: false)
        window.orderFrontRegardless()
        defer { window.close() }

        let model = ChatLoomHistoryModel(frame: frame)
        let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
        window.mount(model.container)
        let view = try host.pinsInScene()
        host.pins.photos.isEnabled = true

        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        func makeRow(_ id: Int32, itemType: ChatItemType) throws -> ChatCompactTextItem {
            let msg = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: group.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_700_000_000 + id * 5, flags: [.Incoming], author: alice, text: "Message \(id)", peers: SimpleDictionary([group.id: group, alice.id: alice]))
            let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: .MessageEntry(msg, msg.index, true, .bubble, itemType, nil, .init(nil, .init(chatTheme: theme))), interaction: interaction, presentation: theme, channelCommentButton: false))
            _ = item.makeSize(frame.width)
            return item
        }
        let initial: [HostedRowItem] = try [7, 6, 5, 4, 3, 2, 1].map { (i: Int32) in
            let itemType: ChatItemType = i == 7 ? .Full(rank: nil, rankType: .none, header: .short) : .Short(rank: nil, rankType: .none, header: i == 1 ? .normal : .short)
            return try makeRow(i, itemType: itemType)
        }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: initial.enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        host.list.view.updateNow()
        func photos() throws -> [LoomRecord] {
            try XCTUnwrap(view.runtime.value(of: "senderPhotos")?.asList).compactMap { if case let .record(photo) = $0 { photo } else { nil } }
        }
        let whole = try XCTUnwrap(photos().first)
        XCTAssertEqual(try photos().count, 1)

        let updatedRow4 = try makeRow(3, itemType: .Full(rank: nil, rankType: .none, header: .short))
        let splitItems: [HostedRowItem] = [initial[0], initial[1], initial[2], updatedRow4, initial[5], initial[6]]
        host.surfaceBeginMotion(initial, range: NSRange(location: 0, length: initial.count), removing: [initial[3].stableId], reshaping: [updatedRow4.stableId])
        host.surfacePresent(splitItems, animated: false, hold: nil, inserted: [], morphing: [])
        host.surfaceEndMotion(ChatLoomHistoryMotion(slides: true, fadeOut: [initial[3].stableId]), items: splitItems, range: NSRange(location: 0, length: splitItems.count))
        let split = try photos()
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(split.last?["id"], whole["id"])
        XCTAssertNotEqual(split.first?["id"], whole["id"])
        let id = try XCTUnwrap(whole["id"]?.asString)
        XCTAssertNotNil(view.element(id: "photo:" + id))
    }
}
