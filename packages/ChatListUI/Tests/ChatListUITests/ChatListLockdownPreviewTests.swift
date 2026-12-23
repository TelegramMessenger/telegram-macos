import XCTest
import Foundation
import LoomAppKit; import FoundationUtils; import Colors
import Postbox
import TelegramCore
import TelegramUtils
import TelegramMedia
import ChatModeTypes
import LoomCore
@testable import ChatListUI

final class ChatListLockdownPreviewTests: XCTestCase {
    private let enabledKey = "lockdown_mode_enabled", mediaRuleKey = "lockdown_mode_rule_media"
    private var savedEnabled: Any?, savedMediaRule: Any?
    private let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(8_810_001))
    private let strangerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(8_810_002))
    private let emojiFileId: Int64 = 5_368_324_170_671_202_286
    private let messageText = "Hi \u{1F600} there"

    override func setUp() {
        super.setUp()
        UITestBootstrap.install(); ChatListUIHooks.install(.placeholder)
        TelegramUtilsHooks.install(TelegramUtilsHooks(isLite: { _ in false }))
        savedEnabled = UserDefaults.standard.object(forKey: enabledKey)
        savedMediaRule = UserDefaults.standard.object(forKey: mediaRuleKey)
    }

    override func tearDown() {
        if let savedEnabled { UserDefaults.standard.set(savedEnabled, forKey: enabledKey) } else { UserDefaults.standard.removeObject(forKey: enabledKey) }
        if let savedMediaRule { UserDefaults.standard.set(savedMediaRule, forKey: mediaRuleKey) } else { UserDefaults.standard.removeObject(forKey: mediaRuleKey) }
        LockdownContentPolicy.update(account: accountId, contacts: [])
        super.tearDown()
    }

    private func setLockdown(enabled: Bool, media: String) {
        UserDefaults.standard.set(enabled, forKey: enabledKey); UserDefaults.standard.set(media, forKey: mediaRuleKey)
    }

    private func user(_ id: PeerId) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: "Nick", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private var entities: [MessageTextEntity] { [MessageTextEntity(range: 3 ..< 5, type: .CustomEmoji(stickerPack: nil, fileId: emojiFileId))] }

    private func message(incoming: Bool, id: Int32 = Int32.random(in: 1000 ..< Int32.max)) -> Message {
        Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: strangerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user(incoming ? strangerId : accountId), text: messageText, attributes: [TextEntitiesMessageAttribute(entities: entities)], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func embeddedPreview() -> ChatListPreviewText {
        var text = ChatListPreviewText(messageText); text.embedEmoji(entities, associatedMedia: [:], ignoreSpoiler: true); return text
    }

    private func embeddedIds(_ text: ChatListPreviewText) -> [Int64] {
        text.marks.compactMap { if case let .emoji(id, _, _) = $0.style { return id }; return nil }
    }

    func testDirectEmojiPreviewMatchesEmbeddedRunsAndRespectsLockdown() throws {
        setLockdown(enabled: false, media: "never")
        let original = message(incoming: true)
        func emoji(_ range: Range<Int>) -> MessageTextEntity { .init(range: range, type: .CustomEmoji(stickerPack: nil, fileId: emojiFileId)) }
        for (string, ranges) in [("😀", [0..<2]), ("你好😀!", [2..<4]), ("😀😁", [0..<2, 2..<4]), ("a😀 b😀", [1..<3, 5..<7]), ("👩🏽‍🔬 test", [0..<7])] {
            let ents = ranges.map(emoji)
            let input = original.withUpdatedText(string).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: ents)])
            var text = ChatListPreviewText(string); text.embedEmoji(ents, associatedMedia: [:], ignoreSpoiler: true)
            XCTAssertEqual(try XCTUnwrap(ChatListLoomRows.directPreview(input)), ChatListLoomRows.previewSpans(text))
        }
        for ents in [[emoji(3..<5), emoji(3..<5)], [emoji(3..<4)], [emoji(4..<6)], [emoji(10..<12)],
                     [emoji(3..<5), MessageTextEntity(range: 0..<5, type: .Spoiler)], [MessageTextEntity(range: 0..<2, type: .Italic), emoji(3..<5)]] {
            XCTAssertNil(ChatListLoomRows.directPreview(original.withUpdatedAttributes([TextEntitiesMessageAttribute(entities: ents)])))
        }
        setLockdown(enabled: true, media: "ask"); XCTAssertNil(ChatListLoomRows.directPreview(original))
        LockdownContentPolicy.reveal(original.id); XCTAssertNotNil(ChatListLoomRows.directPreview(original))
        setLockdown(enabled: true, media: "never"); XCTAssertNil(ChatListLoomRows.directPreview(original))
    }

    func testLockdownPolicyModesRevealContactsDraftsAndIcons() {
        let preview = embeddedPreview()
        XCTAssertEqual(embeddedIds(preview), [emojiFileId])
        XCTAssertEqual(Set(LoomSpans.parse(ChatListLoomRows.previewSpans(preview)).runs.compactMap(\.emoji)), [String(emojiFileId)])

        setLockdown(enabled: true, media: "ask")
        let stranger = message(incoming: true)
        XCTAssertTrue(LockdownContentPolicy.restricts(stranger))
        let hidden = ChatListLockdownPreview.text(preview, message: stranger)
        XCTAssertTrue(embeddedIds(hidden).isEmpty); XCTAssertEqual(hidden.text, messageText)
        XCTAssertTrue(LoomSpans.parse(ChatListLoomRows.previewSpans(hidden)).runs.compactMap(\.emoji).isEmpty)

        LockdownContentPolicy.reveal(stranger.id)
        XCTAssertEqual(embeddedIds(ChatListLockdownPreview.text(preview, message: stranger)), [emojiFileId])

        setLockdown(enabled: true, media: "never")
        XCTAssertTrue(LoomSpans.parse(ChatListLoomRows.previewSpans(ChatListLockdownPreview.text(preview, message: stranger))).runs.compactMap(\.emoji).isEmpty)

        setLockdown(enabled: true, media: "ask")
        XCTAssertEqual(embeddedIds(ChatListLockdownPreview.text(preview, message: message(incoming: false))), [emojiFileId])
        LockdownContentPolicy.update(account: accountId, contacts: [strangerId])
        XCTAssertEqual(embeddedIds(ChatListLockdownPreview.text(preview, message: message(incoming: true))), [emojiFileId])
        LockdownContentPolicy.update(account: accountId, contacts: [])
        for (enabled, media) in [(true, "allow"), (false, "never")] {
            setLockdown(enabled: enabled, media: media)
            XCTAssertEqual(embeddedIds(ChatListLockdownPreview.text(preview, message: message(incoming: true))), [emojiFileId])
        }

        let draft = EngineChatList.Draft(text: "draft", entities: [])
        XCTAssertTrue(ChatListLockdownPreview.text(preview, message: message(incoming: true), draft: draft, restricts: { _ in true }) == preview)
        XCTAssertTrue(ChatListLockdownPreview.text(preview, message: nil, restricts: { _ in true }) == preview)
        XCTAssertTrue(ChatListLockdownPreview.text(preview, message: message(incoming: true), restricts: { _ in false }) == preview)

        let bundled = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 5), partialReference: nil, resource: LocalBundleResource(name: "Icon_Star", ext: "", color: nil), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [], alternativeRepresentations: [])
        let topic = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 6), partialReference: nil, resource: ForumTopicIconResource(title: "T", bgColors: [PlatformColor(0xff0000)], strokeColors: [PlatformColor(0x0000ff)], iconColor: 0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: nil, attributes: [], alternativeRepresentations: [])
        var icons = ChatListPreviewText("a")
        for (id, orig, file) in [(Int64(5), "*", bundled), (6, "~~6~~", topic), (7, "~~7~~", nil)] as [(Int64, String, TelegramMediaFile?)] {
            icons.append(ChatListPreviewText(clown, style: .emoji(fileId: id, text: orig, file: file)))
        }
        let filtered = ChatListLockdownPreview.text(icons, message: message(incoming: true), restricts: { _ in true })
        XCTAssertEqual(embeddedIds(filtered), [5, 6]); XCTAssertTrue(filtered.text.hasSuffix("\u{2026}")); XCTAssertFalse(filtered.text.contains("~~"))
    }
}
