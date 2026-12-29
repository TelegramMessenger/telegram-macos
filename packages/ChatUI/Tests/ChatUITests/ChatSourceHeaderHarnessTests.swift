import XCTest
import TelegramCore
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
import ChatHistoryModel
import InAppSettings
import TelegramContext
import TelegramTheme
import TelegramUtils
import ThemeSettings
import ColorPalette
@testable import ChatUI

final class ChatSourceHeaderHarnessTests: ChatUITestCase {
    private let accountId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))
    private var presentation: TelegramPresentationTheme!

    override func setUp() {
        super.setUp()
        saveEffects()
        presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
    }

    private func user(_ id: Int64, _ title: String) -> TelegramUser {
        makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), firstName: title)
    }

    private func channel(_ id: Int64, forum: Bool) -> TelegramChannel {
        makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), title: forum ? "Forum" : "Direct", info: .group(.init(flags: [])), flags: forum ? [.isForum] : [.isMonoforum], adminRights: .init(rights: [.canManageDirect]))
    }

    private func fixture(chat: EngineRawPeer, topicInfo: Bool = false, album: Bool = false, sameSender: Bool = false) -> [EngineRawMessageHistoryEntry] {
        let authors = [user(501, "Mike"), user(502, "Widget Bot")]
        return (album ? [0, 0, 1, 1] : [0, 1, 0]).enumerated().map { index, source in
            let author = authors[source]
            var peers: [EnginePeer.Id: EngineRawPeer] = [chat.id: chat]
            if !topicInfo { authors.forEach { peers[$0.id] = $0 } }
            let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: Int64(index + 1)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let msg = EngineRawMessage(stableId: UInt32(index + 1), stableVersion: 0, id: EngineMessage.Id(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)), globallyUniqueId: nil, groupingKey: album ? Int64(source + 1) : nil, groupInfo: album ? EngineMessage.GroupInfo(stableId: UInt32(source + 1)) : nil, threadId: author.id.toInt64(), timestamp: 1_793_673_600 + Int32(index), flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: sameSender ? nil : .init(author: author, source: author, sourceMessageId: EngineMessage.Id(peerId: author.id, namespace: Namespaces.Message.Cloud, id: Int32(index + 20)), date: 1_793_673_500, authorSignature: nil, psaType: nil, flags: []), author: sameSender ? authors[0] : author, text: "Source \(index + 1)", attributes: [], media: album ? [image] : [], peers: EngineSimpleDictionary(peers), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: topicInfo ? .init(title: source == 0 ? "Topic A" : "Topic B", icon: nil, iconColor: 0, isClosed: false) : nil, associatedStories: [:])
            return EngineRawMessageHistoryEntry(message: msg, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
        }
    }

    private func history(_ input: [EngineRawMessageHistoryEntry], location: ChatLocation?, state: MonoforumUIState? = .sidebar, album: Bool = false) -> [ChatHistoryEntry] {
        messageEntries(input, location: location, dayGrouping: true, renderType: .bubble, groupingPhotos: album, chatTheme: presentation, monoforumState: state, accountPeerId: accountId)
    }

    private func sepCount(_ entries: [ChatHistoryEntry]) -> Int { entries.filter { if case .topicSeparator = $0 { return true }; return false }.count }

    private func assertPreserved(_ input: [EngineRawMessageHistoryEntry], _ output: [ChatHistoryEntry]) {
        let msgs = output.flatMap(\.messages).sorted { $0.id.id < $1.id.id }
        XCTAssertEqual(msgs.count, input.count)
        for (o, r) in zip(input.map(\.message), msgs) {
            XCTAssertTrue(r.id == o.id && r.text == o.text && r.threadId == o.threadId && r.forwardInfo == o.forwardInfo && r.media.count == o.media.count)
        }
        XCTAssertEqual(output.filter { if case .DateEntry = $0 { return true }; return false }.count, 1)
    }

    func testSourceHeaderExclusionsForumDividersAndGroupingBreaks() {
        let saved = fixture(chat: user(100, "Saved Messages"))
        for state in [MonoforumUIState.sidebar, .vertical, .horizontal] {
            let out = history(saved, location: .peer(accountId), state: state)
            assertPreserved(saved, out); XCTAssertEqual(sepCount(out), 0)
        }
        XCTAssertEqual(sepCount(history(saved, location: nil)), 0)
        for id: Int64 in [708513, 1271266957, 489000] {
            let special = user(id, "Special")
            XCTAssertEqual(sepCount(history(fixture(chat: special), location: .peer(special.id))), 0)
        }
        let savedAlbums = fixture(chat: user(100, "Saved Messages"), album: true)
        let savedAlbumOut = history(savedAlbums, location: .peer(accountId), album: true)
        assertPreserved(savedAlbums, savedAlbumOut)
        XCTAssertTrue(sepCount(savedAlbumOut) == 0 && savedAlbumOut.filter { if case .groupedPhotos = $0 { return true }; return false }.count == 2)

        for (chat, topicInfo) in [(channel(1000, forum: true), true), (channel(1001, forum: false), false)] {
            let input = fixture(chat: chat, topicInfo: topicInfo)
            let out = history(input, location: .peer(chat.id))
            assertPreserved(input, out); XCTAssertEqual(sepCount(out), 2)
            XCTAssertEqual(sepCount(history(input, location: .makeSaved(chat.id, threadId: 501))), 0)
            XCTAssertEqual(sepCount(history(input, location: .peer(chat.id), state: nil)), 0)
        }

        let direct = channel(1001, forum: false), sameInput = fixture(chat: direct, sameSender: true)
        let separated = Array(repeating: ChatItemType.Full(rank: nil, rankType: .none, header: .normal), count: sameInput.count)
        for bubbled in [true, false] {
            func project(_ loc: ChatLocation, _ state: MonoforumUIState?) -> [ChatHistoryEntry] {
                messageEntries(sameInput, location: loc, renderType: bubbled ? .bubble : .list, chatTheme: presentation, monoforumState: state, accountPeerId: accountId)
            }
            let visible = project(.peer(direct.id), .sidebar), hidden = project(.peer(direct.id), nil), selected = project(.makeSaved(direct.id, threadId: 501), .sidebar)
            XCTAssertTrue(sepCount(visible) == 2 && visible.compactMap(\.itemType) == separated && sepCount(hidden) == 0 && hidden.compactMap(\.itemType) != separated && selected.compactMap(\.itemType) == hidden.compactMap(\.itemType))
        }
    }
}
