import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testForwardedLocationKeepsItsRowAndShowsTheForwardHeader() throws {
        let context = try sharedCardAccount()
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Sender")
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Alice")
        let forwards: [(String, MessageForwardInfo)] = [
            ("user", MessageForwardInfo(author: author, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])),
            ("hidden", MessageForwardInfo(author: nil, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: "Hidden Name", psaType: nil, flags: []))
        ]
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        for venue in [false, true] {
            let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil,
                                       venue: venue ? MapVenue(title: "Cafe", address: "12 Market Street", provider: nil, id: nil, type: nil) : nil)
            for render: ChatItemRenderType in [.bubble, .list] {
                func row(_ info: MessageForwardInfo?) throws -> ChatCompactLocationItem {
                    let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [map], forwardInfo: info)
                    let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                    let item = try XCTUnwrap(ChatCompactLocationItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme),
                                             "venue \(venue) \(render) forward \(info != nil)")
                    _ = item.makeSize(460, oldWidth: 0)
                    return item
                }
                let plain = try row(nil)
                XCTAssertNil(plain.forwardHeader)
                for (name, info) in forwards {
                    let forwarded = try row(info)
                    let header = try XCTUnwrap(forwarded.forwardHeader, "\(name) venue \(venue) \(render)")
                    XCTAssertGreaterThan(forwarded.height, plain.height, "\(name) venue \(venue) \(render)")
                    XCTAssertEqual(forwarded.geometry.content.minY, plain.geometry.content.minY + (render == .list ? header.height : 0) + (render == .bubble ? forwarded.forwardHeight : 0), accuracy: 0.5, "\(name) venue \(venue) \(render) content offset")
                    if render == .bubble { XCTAssertGreaterThanOrEqual(forwarded.height, plain.height + header.height, "\(name) venue \(venue)") }
                    if render == .bubble {
                        let origin = header.origin(authorHeight: forwarded.mediaHeader?.height, bubble: forwarded.geometry.bubble, incoming: true)
                        XCTAssertLessThanOrEqual(origin.y + header.text.layoutSize.height, forwarded.geometry.content.minY, "\(name) venue \(venue)")
                        XCTAssertGreaterThanOrEqual(forwarded.geometry.bubble.width, header.text.layoutSize.width, "\(name) venue \(venue)")
                    }
                }
            }
        }
    }
}
