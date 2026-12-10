import AppKit
import ChatHistoryModel
import ChatModeTypes
import ColorPalette
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import ThemeSettings
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private struct ReactedLine {
        let id: Int32
        let author: TelegramUser
        let incoming: Bool
        let reactions: [MessageReaction]
        let recent: [ReactionsMessageAttribute.RecentPeer]
    }

    private func reactedGroupEntries(group: TelegramGroup, me: TelegramUser, others: [TelegramUser], renderType: ChatItemRenderType) -> [ChatHistoryEntry] {
        let lines = [
            ReactedLine(id: 1, author: others[0], incoming: true,
                        reactions: [MessageReaction(value: .builtin("👍"), count: 2, chosenOrder: nil)], recent: []),
            ReactedLine(id: 2, author: others[1], incoming: true,
                        reactions: [MessageReaction(value: .builtin("❤"), count: 1, chosenOrder: 0)], recent: []),
            ReactedLine(id: 3, author: me, incoming: false,
                        reactions: [MessageReaction(value: .builtin("🔥"), count: 1, chosenOrder: nil)],
                        recent: [.init(value: .builtin("🔥"), isLarge: false, isUnseen: false, isMy: false, peerId: others[0].id, timestamp: nil)]),
            ReactedLine(id: 4, author: others[1], incoming: true,
                        reactions: [MessageReaction(value: .builtin("😁"), count: 3, chosenOrder: nil), MessageReaction(value: .builtin("🎉"), count: 1, chosenOrder: 0)], recent: [])
        ]
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[group.id] = group
        peers[me.id] = me
        for other in others { peers[other.id] = other }
        return lines.map { line in
            let attribute = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: line.reactions, recentPeers: line.recent, topPeers: [])
            let message = Message(stableId: UInt32(line.id), stableVersion: 0, id: MessageId(peerId: group.id, namespace: Namespaces.Message.Cloud, id: line.id),
                                  globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000 + line.id * 60,
                                  flags: line.incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                                  author: line.author, text: "Message number \(line.id)", attributes: [attribute], media: [], peers: peers,
                                  associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            return .MessageEntry(message, message.index, true, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
    }

    func testOthersReactionsAreDrawnInListModeLikeInBubbles() throws {
        ChatMediaUIHooks.install(.placeholder)
        let context = try sharedCardAccount()
        context.reactions.installAvailable(ChatBubbleCorpus.availableReactions())
        let me = user(context.peerId, name: "Me")
        let others = [user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(31)), name: "Alice"),
                      user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(32)), name: "Bob")]
        let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(30)), title: "Group", photo: [],
                                  participantCount: 3, role: .member, membership: .Member, flags: [], defaultBannedRights: nil,
                                  migrationReference: nil, creationDate: 0, version: 0)
        let seeded = expectation(description: "Seed group peers")
        let seed = context.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([me, group] + others, update: { _, updated in updated })
        }.start(completed: { seeded.fulfill() })
        wait(for: [seeded], timeout: 5)
        seed.dispose()

        let previousTheme = theme
        defer { telegramUpdateTheme(previousTheme, animated: false) }
        for renderType: ChatItemRenderType in [.bubble, .list] {
            telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: renderType == .bubble, fontSize: 13,
                                              wallpaper: ThemeWallpaper(), liquidGlass: false), animated: false)
            let interaction = ChatInteraction(chatLocation: .peer(group.id), context: context, mode: .history)
            let entries = reactedGroupEntries(group: group, me: me, others: others, renderType: renderType)
            let rows = prepareRows(entries, interaction: interaction)
            let items = rows.compactMap { $0 as? ChatCompactTextItem }
            XCTAssertEqual(items.count, entries.count, "\(renderType)")

            let frame = CGRect(x: 0, y: 0, width: 520, height: 900)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let content = try XCTUnwrap(window.contentView)
            let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
            let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: environment, frame: frame, bubbleShape: .direct))
            content.addSubview(list.view)
            list.set(newestFirst: Array(rows.reversed()), animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
            window.displayIfNeeded()

            for item in items {
                let id = try XCTUnwrap(item.message?.id.id)
                let layout = try XCTUnwrap(item.reactionsLayout, "\(renderType) message \(id) has no reactions layout")
                let expected = Set(layout.reactions.map { "reaction-" + ChatLoomDrawnReactions.id($0.value.value) })
                XCTAssertFalse(expected.isEmpty)
                let key = list.key(for: item)
                XCTAssertNotNil(list.drawnRows?.registration(for: key), "\(renderType) message \(id) is not drawn")
                let row = try XCTUnwrap(list.realizedRowElement(key: key), "\(renderType) message \(id) is not realized")
                let rowRect = try XCTUnwrap(list.drawnRowRect(key: key))
                var drawn = Set<String>()
                row.forEachDescendant { element in
                    guard expected.contains(element.style.id), element.rendered else { return }
                    let chip = element.frame
                    XCTAssertGreaterThan(chip.width, 0, "\(renderType) \(element.style.id)")
                    XCTAssertGreaterThan(chip.height, 0, "\(renderType) \(element.style.id)")
                    XCTAssertLessThanOrEqual(chip.maxY, rowRect.height + 0.5, "\(renderType) \(element.style.id) sits below its row")
                    drawn.insert(element.style.id)
                }
                XCTAssertEqual(drawn, expected, "\(renderType) message \(id)")
            }
        }
    }

    func testListModePhotosVideosAndAlbumsShowTheirReactions() throws {
        ChatMediaUIHooks.install(.placeholder)
        let context = try sharedCardAccount()
        context.reactions.installAvailable(ChatBubbleCorpus.availableReactions())
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(41)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let previousTheme = theme
        defer { telegramUpdateTheme(previousTheme, animated: false) }
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), animated: false)
        let others = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 2, chosenOrder: nil)],
                                               recentPeers: [], topPeers: [])
        func photo(_ id: Int32, caption: String, reacted: Bool, group: MessageGroupInfo? = nil) -> Message {
            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: Int64(id)),
                                                                   progressiveSizes: [], immediateThumbnailData: nil)
            let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(id)), representations: [representation],
                                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil,
                           groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, threadId: nil, timestamp: 1_800_000_000 + id, flags: [.Incoming],
                           tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: caption,
                           attributes: reacted ? [others] : [], media: [image], peers: SimpleDictionary([peer.id: peer]), associatedMessages: .init(),
                           associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        func entry(_ message: Message) -> ChatHistoryEntry {
            .MessageEntry(message, message.index, true, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        func row(_ entry: ChatHistoryEntry) throws -> ChatCompactMediaItem {
            let item = try XCTUnwrap(prepareRows([entry], interaction: interaction).first as? ChatCompactMediaItem)
            _ = item.makeSize(460, oldWidth: 0)
            return item
        }
        let album = MessageGroupInfo(stableId: 77)
        let cases: [(String, ChatHistoryEntry, ChatHistoryEntry)] = [
            ("photo", entry(photo(1, caption: "", reacted: false)), entry(photo(1, caption: "", reacted: true))),
            ("captioned", entry(photo(2, caption: "Look at this", reacted: false)), entry(photo(2, caption: "Look at this", reacted: true))),
            ("album", .groupedPhotos([entry(photo(3, caption: "", reacted: false, group: album)), entry(photo(4, caption: "", reacted: false, group: album))], groupInfo: album),
             .groupedPhotos([entry(photo(3, caption: "", reacted: true, group: album)), entry(photo(4, caption: "", reacted: false, group: album))], groupInfo: album))
        ]
        for (name, plain, reacted) in cases {
            let base = try row(plain)
            let item = try row(reacted)
            XCTAssertNil(base.reactionsFrame, name)
            XCTAssertNotNil(item.reactionsLayout, name)
            let frame = try XCTUnwrap(item.reactionsFrame, "\(name): a list-mode media row has no reactions frame")
            XCTAssertGreaterThanOrEqual(frame.minY, max(item.geometry.media.maxY, item.geometry.caption?.maxY ?? 0), name)
            XCTAssertLessThanOrEqual(frame.maxY, item.height + 0.5, name)
            XCTAssertEqual(frame.size, try XCTUnwrap(item.reactionsLayout).size, name)
            XCTAssertGreaterThan(item.height, base.height, name)
        }
    }
}
