@testable import ClientApp
import Foundation
import Postbox
import TelegramCore
import XCTest

final class ClientKeyboardTests: XCTestCase {
    private func button(_ title: String, _ action: ReplyMarkupButtonAction = .text) -> ReplyMarkupButton { ReplyMarkupButton(title: title, titleWhenForwarded: nil, action: action, style: nil) }

    func testKeysFillTheWidth() {
        let keys = ClientKeyboard.keys([[button("A"), button("B"), button("C")], [button("D")]], in: CGRect(x: 10, y: 20, width: 200, height: 70))
        XCTAssertEqual(keys.map(\.title), ["A", "B", "C", "D"])
        XCTAssertEqual(keys[2].frame.maxX, 210)
        XCTAssertEqual(keys[3].frame, CGRect(x: 10, y: 56, width: 200, height: 34))
        XCTAssertEqual(keys[1].frame.minX - keys[0].frame.maxX, ClientKeyboard.gap)
        XCTAssertEqual(ClientKeyboard.height(2), 70)
        XCTAssertEqual(ClientKeyboard.height(0), 0)
    }

    func testAKeyboardStaysInItsTopic() {
        let peer = SamplePeers.id(7, Namespaces.Peer.CloudChannel), markup = ReplyMarkupMessageAttribute(rows: [ReplyMarkupRow(buttons: [button("A")])], flags: [], placeholder: nil)
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 5), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: 3, timestamp: 1, flags: [.Incoming], tags: [], globalTags: [],
                              localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [markup], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        XCTAssertEqual(ClientKeyboard.latest([message], in: PeerAndThreadId(peerId: peer, threadId: 3))?.id, message.id)
        XCTAssertNil(ClientKeyboard.latest([message], in: PeerAndThreadId(peerId: peer, threadId: 4)))
        XCTAssertEqual(ClientKeyboard.latest([message], in: PeerAndThreadId(peerId: peer, threadId: nil))?.id, message.id)
    }

    func testOnlySupportedActionsWork() {
        let data = MemoryBuffer(data: Data([1]))
        XCTAssertTrue(ClientKeyboard.works(.callback(requiresPassword: false, data: data)))
        for action in [ReplyMarkupButtonAction.callback(requiresPassword: true, data: data), .payment, .requestMap, .openWebView(url: "https://telegram.org", simple: true)] { XCTAssertFalse(ClientKeyboard.works(action)) }
    }
}
