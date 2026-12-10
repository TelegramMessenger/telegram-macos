import XCTest
import AppKit
import TGUIKit
import Postbox
import TelegramCore
import TelegramUtils
import TelegramMediaUtils
import InlineStickerLayer
import LoomCore
@testable import ChatListUI

final class ChatListLockdownPreviewTests: XCTestCase {
    private let enabledKey = "lockdown_mode_enabled"
    private let mediaRuleKey = "lockdown_mode_rule_media"
    private var savedEnabled: Any?
    private var savedMediaRule: Any?

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        if !ChatListUIHooks.isInstalled { ChatListUIHooks.install(.placeholder) }
        TelegramUtilsHooks.install(TelegramUtilsHooks(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { _ in "" }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { PeerId(0) }))
        savedEnabled = UserDefaults.standard.object(forKey: enabledKey)
        savedMediaRule = UserDefaults.standard.object(forKey: mediaRuleKey)
    }

    override func tearDown() {
        restore(savedEnabled, forKey: enabledKey)
        restore(savedMediaRule, forKey: mediaRuleKey)
        LockdownContentPolicy.update(account: accountId, contacts: [])
        super.tearDown()
    }

    private func restore(_ value: Any?, forKey key: String) {
        if let value {
            UserDefaults.standard.set(value, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func setLockdown(enabled: Bool, media: String) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
        UserDefaults.standard.set(media, forKey: mediaRuleKey)
    }

    private let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(8_810_001))
    private let strangerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(8_810_002))
    private let emojiFileId: Int64 = 5_368_324_170_671_202_286
    private let messageText = "Hi \u{1F600} there"

    private func user(_ id: PeerId) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: "Nick", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private var entities: [MessageTextEntity] {
        let start = ("Hi " as NSString).length
        let length = ("\u{1F600}" as NSString).length
        return [MessageTextEntity(range: start ..< start + length, type: .CustomEmoji(stickerPack: nil, fileId: emojiFileId))]
    }

    private func message(incoming: Bool, id: Int32 = 1) -> Message {
        let author = user(incoming ? strangerId : accountId)
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: strangerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: messageText, attributes: [TextEntitiesMessageAttribute(entities: entities)], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func embeddedPreview() -> NSAttributedString {
        let text = NSMutableAttributedString(string: messageText, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.gray])
        InlineStickerItem.apply(to: text, associatedMedia: [:], entities: entities, isPremium: true, ignoreSpoiler: true)
        return text
    }

    private func embeddedIds(_ text: NSAttributedString) -> [Int64] {
        var ids: [Int64] = []
        text.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: text.length), options: []) { value, _, _ in
            if let item = value as? InlineStickerItem, case let .attribute(emoji) = item.source { ids.append(emoji.fileId) }
        }
        return ids
    }

    private func rowEmojiRuns(_ text: NSAttributedString) -> [String] {
        var result: [String] = []
        for value in [ChatListLoomRows.spans(text, base: .gray), ChatListLoomRows.chipSpans(text, base: .gray, block: nil)] {
            if case let .spans(parsed) = value {
                result.append(contentsOf: parsed.rich.runs.compactMap { $0.emoji })
            }
        }
        return result
    }

    func testTheUnpatchedPreviewCarriesTheAnimatedEmojiIntoTheRow() {
        let preview = embeddedPreview()
        XCTAssertEqual(embeddedIds(preview), [emojiFileId])
        XCTAssertEqual(Set(rowEmojiRuns(preview)), [String(emojiFileId)])
    }

    func testLockdownAskHidesAStrangersCustomEmojiInTheChatListRowAndKeepsItsText() {
        setLockdown(enabled: true, media: "ask")
        let stranger = message(incoming: true, id: Int32.random(in: 1000 ..< Int32.max))
        XCTAssertTrue(LockdownContentPolicy.restricts(stranger))
        let shown = ChatListLockdownPreview.text(embeddedPreview(), message: stranger)
        XCTAssertTrue(embeddedIds(shown).isEmpty)
        XCTAssertTrue(rowEmojiRuns(shown).isEmpty)
        XCTAssertEqual(shown.string, messageText)
    }

    func testLockdownNeverHidesItEvenAfterTheChatRevealedTheMessage() {
        setLockdown(enabled: true, media: "never")
        let stranger = message(incoming: true, id: Int32.random(in: 1000 ..< Int32.max))
        LockdownContentPolicy.reveal(stranger.id)
        let shown = ChatListLockdownPreview.text(embeddedPreview(), message: stranger)
        XCTAssertTrue(rowEmojiRuns(shown).isEmpty)
    }

    func testARevealedMessageUnderAskShowsItsEmojiAgain() {
        setLockdown(enabled: true, media: "ask")
        let stranger = message(incoming: true, id: Int32.random(in: 1000 ..< Int32.max))
        LockdownContentPolicy.reveal(stranger.id)
        XCTAssertEqual(embeddedIds(ChatListLockdownPreview.text(embeddedPreview(), message: stranger)), [emojiFileId])
    }

    func testContactsOutgoingAllowAndLockdownOffKeepTheEmoji() {
        setLockdown(enabled: true, media: "ask")
        XCTAssertEqual(embeddedIds(ChatListLockdownPreview.text(embeddedPreview(), message: message(incoming: false))), [emojiFileId])
        LockdownContentPolicy.update(account: accountId, contacts: [strangerId])
        XCTAssertEqual(embeddedIds(ChatListLockdownPreview.text(embeddedPreview(), message: message(incoming: true, id: Int32.random(in: 1000 ..< Int32.max)))), [emojiFileId])
        LockdownContentPolicy.update(account: accountId, contacts: [])
        setLockdown(enabled: true, media: "allow")
        XCTAssertEqual(embeddedIds(ChatListLockdownPreview.text(embeddedPreview(), message: message(incoming: true, id: Int32.random(in: 1000 ..< Int32.max)))), [emojiFileId])
        setLockdown(enabled: false, media: "never")
        XCTAssertEqual(embeddedIds(ChatListLockdownPreview.text(embeddedPreview(), message: message(incoming: true, id: Int32.random(in: 1000 ..< Int32.max)))), [emojiFileId])
    }

    func testTheOwnDraftKeepsItsEmojiAndNoMessageChangesNothing() {
        let draft = EngineChatList.Draft(text: "draft", entities: [])
        let preview = embeddedPreview()
        XCTAssertTrue(ChatListLockdownPreview.text(preview, message: message(incoming: true), draft: draft, restricts: { _ in true }) === preview)
        XCTAssertTrue(ChatListLockdownPreview.text(preview, message: nil, restricts: { _ in true }) === preview)
        XCTAssertTrue(ChatListLockdownPreview.text(preview, message: message(incoming: true), restricts: { _ in false }) === preview)
    }

    func testBundledAndTopicIconsStayAndPlaceholdersBecomeAnEllipsis() {
        let bundled = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 5), partialReference: nil, resource: LocalBundleResource(name: "Icon_Star", ext: "", color: nil), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [], alternativeRepresentations: [])
        let topic = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 6), partialReference: nil, resource: ForumTopicIconResource(title: "T", bgColors: [.red], strokeColors: [.blue], iconColor: 0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: nil, attributes: [], alternativeRepresentations: [])
        let text = NSMutableAttributedString(string: "a", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        for item in [InlineStickerItem(source: .attribute(.init(fileId: 5, file: bundled, emoji: "*"))), InlineStickerItem(source: .attribute(.init(fileId: 6, file: topic, emoji: "~~6~~"))), InlineStickerItem(source: .attribute(.init(fileId: 7, file: nil, emoji: "~~7~~")))] {
            text.append(NSAttributedString(string: clown, attributes: [.font: NSFont.systemFont(ofSize: 13), TextInputAttributes.embedded: item]))
        }
        let shown = ChatListLockdownPreview.text(text, message: message(incoming: true), restricts: { _ in true })
        XCTAssertEqual(embeddedIds(shown), [5, 6])
        XCTAssertTrue(shown.string.hasSuffix("\u{2026}"))
        XCTAssertFalse(shown.string.contains("~~"))
    }
}
