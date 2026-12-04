import AppKit
import XCTest
import ChatHistoryModel
import Postbox
import TelegramCore
import TGUIKit
@testable import ChatUI

final class ChatCompactForwardPhotoTests: XCTestCase {
    private let chatId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let authorId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func user(_ id: PeerId, name: String) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil,
                     flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                     profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func message() -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chatId] = user(chatId, name: "Chat")
        peers[authorId] = user(authorId, name: "Mike")
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chatId, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [],
                       peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }

    private func header(withPhoto: Bool) throws -> ChatCompactForward.Header {
        let string = "Forwarded from:## Mike"
        let text = NSMutableAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.black])
        let placeholder = (string as NSString).range(of: "##")
        text.addAttribute(.foregroundColor, value: NSColor.clear, range: placeholder)
        let photo: (peer: Peer, range: NSRange)? = withPhoto ? (user(authorId, name: "Mike"), placeholder) : nil
        let source = ChatCompactForward.Source(string: text, photo: photo, hasLink: true)
        return try XCTUnwrap(ChatCompactForward.measure(source, blockWidth: 250))
    }

    func testMeasuredHeaderKeepsPhotoSlot() throws {
        let withPhoto = try header(withPhoto: true)
        let offset = try XCTUnwrap(withPhoto.photoOffset)
        XCTAssertGreaterThan(offset.x, 0)
        XCTAssertNil(try header(withPhoto: false).photoOffset)
    }

    func testAttachmentStylePathDrawsAvatarAtPlaceholder() throws {
        let header = try header(withPhoto: true)
        var chrome = ChatLoomDrawnRowChrome()
        let bubble = CGRect(x: 0, y: 0, width: 300, height: 80)
        header.append(message: message(), authorHeight: nil, bubble: bubble, rowHeight: 80, incoming: true, suffix: "cf", to: &chrome)
        XCTAssertEqual(chrome.avatars.count, 1)
        let avatar = try XCTUnwrap(chrome.avatars.first)
        XCTAssertEqual(avatar.frame.size, CGSize(width: 14, height: 14))
        XCTAssertEqual(avatar.peer.id, authorId)
        XCTAssertTrue(chrome.regions.contains { $0.0 == .forwardPhoto && $0.1 == avatar.frame })
        XCTAssertTrue(chrome.regions.contains { $0.0 == .forwardName })
        XCTAssertTrue(chrome.families.contains(.avatars))
        let textOrigin = header.origin(authorHeight: nil, bubble: bubble, incoming: true)
        XCTAssertGreaterThan(avatar.frame.minX, textOrigin.x)
        XCTAssertLessThan(avatar.frame.maxX, textOrigin.x + header.text.layoutSize.width)
    }

    func testHeaderWithoutPhotoDrawsNoAvatar() throws {
        let header = try header(withPhoto: false)
        var chrome = ChatLoomDrawnRowChrome()
        header.append(message: message(), authorHeight: nil, bubble: CGRect(x: 0, y: 0, width: 300, height: 80), rowHeight: 80, incoming: true, suffix: "cf", to: &chrome)
        XCTAssertTrue(chrome.avatars.isEmpty)
        XCTAssertFalse(chrome.families.contains(.avatars))
    }

    func testCardStylePathCreatesRowChromeWithAvatar() throws {
        let header = try header(withPhoto: true)
        let backdrop = try XCTUnwrap(ChatLoomBubbleBackdrop.list(width: 300, height: 80))
        var chrome = ChatLoomDrawnChrome(rowItem: nil, rowContext: nil, width: 300, textOffset: 0, backdrop: backdrop, content: CGRect(x: 10, y: 10, width: 200, height: 40),
                                         stamp: CGRect(x: 250, y: 60, width: 40, height: 14), time: nil, edit: nil, state: nil, read: nil,
                                         fillMode: ChatLoomTextBubble.stretchFill, families: [])
        XCTAssertNil(chrome.rowChrome)
        let bubble = CGRect(x: 0, y: 0, width: 300, height: 80)
        chrome.addForward(header, message: message(), account: nil, author: nil, bubble: bubble, incoming: true, suffix: "f")
        let row = try XCTUnwrap(chrome.rowChrome)
        let avatar = try XCTUnwrap(row.avatars.first)
        XCTAssertEqual(row.avatars.count, 1)
        XCTAssertEqual(avatar.frame.size, CGSize(width: 14, height: 14))
        let origin = header.origin(authorHeight: nil, bubble: bubble, incoming: true)
        let offset = try XCTUnwrap(header.photoOffset)
        XCTAssertEqual(avatar.frame.origin, origin.offsetBy(dx: offset.x, dy: offset.y).toScreenPixel)
        XCTAssertEqual(avatar.frame.minX, (origin.x + offset.x).rounded(), accuracy: 1)
        XCTAssertTrue(chrome.extras.regions.contains { $0.0 == .forwardPhoto && $0.1 == avatar.frame })
        XCTAssertTrue(chrome.extras.regions.contains { $0.0 == .forwardName })
        XCTAssertEqual(chrome.extras.parts.count, 1)
        XCTAssertEqual(chrome.heads.count, 1)
        XCTAssertTrue(chrome.families.contains(.avatars))
        XCTAssertTrue(chrome.families.contains(.headers))
    }

    func testCardStylePathWithoutPhotoLeavesRowChromeEmpty() throws {
        let header = try header(withPhoto: false)
        let backdrop = try XCTUnwrap(ChatLoomBubbleBackdrop.list(width: 300, height: 80))
        var chrome = ChatLoomDrawnChrome(rowItem: nil, rowContext: nil, width: 300, textOffset: 0, backdrop: backdrop, content: CGRect(x: 10, y: 10, width: 200, height: 40),
                                         stamp: CGRect(x: 250, y: 60, width: 40, height: 14), time: nil, edit: nil, state: nil, read: nil,
                                         fillMode: ChatLoomTextBubble.stretchFill, families: [])
        chrome.addForward(header, message: message(), account: nil, author: nil, bubble: CGRect(x: 0, y: 0, width: 300, height: 80), incoming: true, suffix: "f")
        XCTAssertNil(chrome.rowChrome)
        XCTAssertFalse(chrome.families.contains(.avatars))
    }
}
