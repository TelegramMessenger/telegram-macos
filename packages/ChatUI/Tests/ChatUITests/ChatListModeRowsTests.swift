import Foundation
import XCTest
import TelegramCore
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
@testable import ChatHistoryModel
import TelegramTheme
import TelegramUtils
import ThemeSettings
import ColorPalette
import ChatModeTypes
@testable import ChatUI

final class ChatListModeRowsTests: ChatUITestCase {
    private let accountId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))
    private let base: Int32 = 1_793_673_600
    private var presentation: TelegramPresentationTheme!

    override func setUp() {
        super.setUp()
        saveEffects()
        presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
    }

    private func user(_ id: Int64, _ title: String, premium: Bool = false, videoAvatar: Bool = false) -> TelegramUser {
        let photo = videoAvatar ? [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 160, height: 160), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: true)] : []
        return makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), firstName: title, photo: photo, flags: premium ? [.isPremium] : [])
    }

    private func history(chat: EngineRawPeer, _ lines: [(author: EngineRawPeer, offset: Int32)]) -> [EngineRawMessageHistoryEntry] {
        let me = user(100, "Me")
        return lines.enumerated().map { index, line in
            var peers: [EnginePeer.Id: EngineRawPeer] = [chat.id: chat, me.id: me]; peers[line.author.id] = line.author
            let msg = makeChatTestMessage(stableId: UInt32(index + 1), id: EngineMessage.Id(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)), timestamp: base + line.offset, flags: line.author.id != accountId ? [.Incoming] : [], author: line.author, text: "Message \(index + 1)", peers: EngineSimpleDictionary(peers))
            return EngineRawMessageHistoryEntry(message: msg, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
        }
    }

    private func headers(_ input: [EngineRawMessageHistoryEntry]) -> [Bool] {
        messageEntries(input, location: input.first.map { .peer($0.message.id.peerId) }, dayGrouping: true, renderType: .list, chatTheme: presentation, accountPeerId: accountId)
            .filter { $0.message != nil && !$0.isFakeMessage }.sorted { $0.message!.id.id < $1.message!.id.id }
            .map { if case .Full = $0.itemType { return true }; return false }
    }

    func testListAuthorGroupingTimestampsSeparatorsAndNotices() {
        let other = user(201, "Other"), me = user(100, "Me"), third = user(202, "Third")
        let group = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(300)), title: "Group", info: .group(.init(flags: [])))

        let extreme = zip(history(chat: other, [(other, 0), (other, 1), (other, 2)]), [Int32.min, Int32.max - 1, Int32.max]).map { e, ts in
            EngineRawMessageHistoryEntry(message: e.message.withUpdatedTimestamp(ts), isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
        }
        XCTAssertEqual(headers(extreme), [true, true, false])
        XCTAssertEqual(headers(history(chat: group, [(other, 0), (other, 20), (me, 40), (other, 60), (me, 80), (me, 100), (third, 120), (third, 130), (other, 140)])), [true, false, true, true, true, false, true, false, true])
        XCTAssertEqual(headers(history(chat: other, [(other, 0), (other, 10), (me, 20), (other, 30), (me, 40), (me, 50), (other, 60)])), [true, false, true, true, true, false, true])
        XCTAssertEqual(headers(history(chat: group, [(other, 0), (other, 60), (other, 60 + simpleDif + 1), (other, 60 + simpleDif + 30)])), [true, false, true, false])

        let baseMsg = history(chat: other, [(other, 0)])[0].message
        let processing = PendingProcessingMessageAttribute(approximateCompletionTime: base + 100)
        let payment = PaidStarsMessageAttribute(stars: StarsAmount(value: 5, nanos: 0), postponeSending: false)
        func project(_ attrs: [EngineMessage.Attribute]) -> [ChatHistoryEntry] {
            messageEntries([EngineRawMessageHistoryEntry(message: baseMsg.withUpdatedAttributes(attrs), isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))], renderType: .list, accountPeerId: accountId)
        }
        let both = project([processing, payment])
        XCTAssertTrue(both.map(\.isFakeMessage) == [true, true, false] && Set(both.map(\.stableId)).count == 3 && Array(both.dropFirst().map(\.stableId)) == project([payment]).map(\.stableId))

        let midnight = Int32(chatDateId(for: base)) - base
        for corr: Int32 in [-30, 0, 30] {
            let start = midnight + corr
            let input = history(chat: group, [(other, start - 10), (other, start + 10), (other, start + 20), (other, start + 30)])
            for (groupDays, unread, expected) in [(true, true, [true, true, false, true]), (true, false, [true, true, false, false]), (false, true, [true, false, false, true]), (false, false, [true, false, false, false])] {
                let rows = messageEntries(input, maxReadIndex: unread ? input[2].message.index : nil, dayGrouping: groupDays, renderType: .list, timeDifference: TimeInterval(corr), chatTheme: presentation, accountPeerId: accountId)
                XCTAssertEqual(rows.contains { $0.stableId == .unread }, unread)
                XCTAssertEqual(rows.filter { if case .DateEntry = $0 { return true }; return false }.count, groupDays ? 2 : 0)
                XCTAssertEqual(rows.compactMap(\.itemType).map { if case .Full = $0 { return true }; return false }, expected)
            }
        }
    }

    func testListAvatarHostingAndHeaderCache() throws {
        XCTAssertFalse(ChatCompactChrome.hostsListAvatar(user(201, "Plain"), hasStories: false))
        XCTAssertTrue(ChatCompactChrome.hostsListAvatar(user(202, "Stories"), hasStories: true))
        XCTAssertTrue(ChatCompactChrome.hostsListAvatar(user(203, "Video", premium: true, videoAvatar: true), hasStories: false))
        XCTAssertFalse(ChatCompactChrome.hostsListAvatar(user(204, "NoPremium", videoAvatar: true), hasStories: false))

        let cache = ChatCompactListHeaderCache(), font = LoomFont.systemFont(ofSize: 13), link = NSObject()
        let key = ChatCompactListHeaderCache.Key(peerId: user(201, "Author").id, text: "Author", color: .black, font: font, openChat: false)
        let source = ChatTextSpans(segments: [.init(key.text, link: link)], color: key.color, font: font)
        let line = try XCTUnwrap(cache.line(key) { source })
        XCTAssertTrue(line.host.lines.count == 1 && (line.host.string as String) == key.text && line.host.size.width > 0 && line.host.links.isEmpty && (line.spans.link(at: 0)?.value as? NSObject) === link)
        let cached = try XCTUnwrap(cache.line(key) { XCTFail(); return source })
        XCTAssertTrue((cached.spans.link(at: 0)?.value as? NSObject) === link && cached.spans.string == line.spans.string)
    }
}
