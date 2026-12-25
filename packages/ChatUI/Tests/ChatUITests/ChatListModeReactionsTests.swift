import Colors
import AppKit
import ChatHistoryModel
import ColorPalette
import InputDataUI
import LoomUI
import Postbox
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import ThemeSettings
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func testAvailableReactions() -> AvailableReactions {
        func media(_ id: Int64, _ resource: TelegramMediaResource, _ mime: String) -> TelegramMediaFile {
            makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), resource: resource, mimeType: mime, size: nil, attributes: [])
        }
        let icons: [(String, PlatformColor)] = [(NSImage.addTemplateName, PlatformColor(.systemBlue)), (NSImage.bookmarksTemplateName, PlatformColor(.systemRed)), (NSImage.actionTemplateName, PlatformColor(.systemOrange)), (NSImage.goRightTemplateName, PlatformColor(.systemYellow)), (NSImage.refreshTemplateName, PlatformColor(.systemPurple))]
        return AvailableReactions(hash: 1, reactions: ["👍", "❤", "🔥", "😁", "🎉"].enumerated().map { i, emoji in
            let base = Int64(9_100_000 + i * 10), f = { media(base + $0, LocalFileMediaResource(fileId: base + $0), "image/webp") }, ic = { media(base + $0, LocalBundleResource(name: icons[i].0, ext: "", color: icons[i].1), "bundle/jpeg") }
            return AvailableReactions.Reaction(isEnabled: true, isPremium: false, value: .builtin(emoji), title: emoji, staticIcon: ic(0), appearAnimation: f(1), selectAnimation: ic(2), activateAnimation: f(3), effectAnimation: f(4), aroundAnimation: nil, centerAnimation: nil)
        })
    }

    func testListModeReactionsForTextPhotosAndAlbums() throws {
        let context = try sharedCardAccount()
        context.reactions.installAvailable(testAvailableReactions())
        let me = user(context.peerId, name: "Me")
        let others = [user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(31)), name: "Alice"), user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(32)), name: "Bob")]
        let group = makeChatTestGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(30)), title: "Group", participantCount: 3)
        let seeded = expectation(description: "seed")
        let seed = context.account.postbox.transaction { $0.updatePeersInternal([me, group] + others, update: { _, u in u }) }.start(completed: { seeded.fulfill() })
        wait(for: [seeded], timeout: 5); seed.dispose()

        let previousTheme = theme
        defer { telegramUpdateTheme(previousTheme, animated: false) }
        let peers = SimpleDictionary<PeerId, Peer>([group.id: group, me.id: me, others[0].id: others[0], others[1].id: others[1]])
        let specs: [(Int32, TelegramUser, Bool, [MessageReaction], [ReactionsMessageAttribute.RecentPeer])] = [
            (1, others[0], true, [.init(value: .builtin("👍"), count: 2, chosenOrder: nil)], []),
            (2, others[1], true, [.init(value: .builtin("❤"), count: 1, chosenOrder: 0)], []),
            (3, me, false, [.init(value: .builtin("🔥"), count: 1, chosenOrder: nil)], [.init(value: .builtin("🔥"), isLarge: false, isUnseen: false, isMy: false, peerId: others[0].id, timestamp: nil)]),
            (4, others[1], true, [.init(value: .builtin("😁"), count: 3, chosenOrder: nil), .init(value: .builtin("🎉"), count: 1, chosenOrder: 0)], [.init(value: .builtin("🎉"), isLarge: false, isUnseen: false, isMy: true, peerId: me.id, timestamp: nil)])
        ]
        for render: ChatItemRenderType in [.bubble, .list] {
            telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: render == .bubble, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), animated: false)
            let interaction = ChatInteraction(chatLocation: .peer(group.id), context: context, mode: .history)
            let entries: [ChatHistoryEntry] = specs.map { id, author, incoming, reactions, recent in
                let m = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: group.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000 + id * 60, flags: incoming ? [.Incoming] : [], author: author, text: "Message \(id)", attributes: [ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: reactions, recentPeers: recent, topPeers: [])], peers: peers)
                return .MessageEntry(m, m.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            }
            let rows = prepareRows(entries, interaction: interaction)
            let items = rows.compactMap { $0 as? ChatCompactTextItem }
            XCTAssertEqual(items.count, entries.count)
            let frame = CGRect(x: 0, y: 0, width: 520, height: 900)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; defer { window.close() }
            let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
            window.contentView?.addSubview(list.view)
            list.set(newestFirst: Array(rows.reversed()), animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
            window.displayIfNeeded()
            for item in items {
                let id = try XCTUnwrap(item.message?.id.id), layout = try XCTUnwrap(item.reactionsLayout)
                let expected = Set(layout.reactions.map { "reaction-" + ChatLoomDrawnReactions.id($0.value.value) })
                let key = list.key(for: item), row = try XCTUnwrap(list.realizedRowElement(key: key)), rowRect = try XCTUnwrap(list.drawnRowRect(key: key))
                var drawn = Set<String>()
                row.forEachDescendant { el in
                    guard expected.contains(el.style.id), list.view.isRendered(el) else { return }
                    XCTAssertTrue(el.frame.width > 0 && el.frame.height > 0 && el.frame.maxY <= rowRect.height + 0.5)
                    drawn.insert(el.style.id)
                }
                XCTAssertEqual(drawn, expected)
                XCTAssertEqual(layout.reactions.flatMap { $0.avatars.map(\.id) }, id == 3 ? [others[0].id] : [])
                if id == 4 {
                    let first = try XCTUnwrap(layout.reactions.first), last = try XCTUnwrap(layout.reactions.last)
                    let s1 = first.rect.size, s2 = last.rect.size
                    layout.measure(for: 1)
                    XCTAssertTrue(!layout.oneLine && first.rect == CGRect(origin: .zero, size: s1) && last.rect == CGRect(origin: CGPoint(x: 0, y: first.rect.maxY + layout.presentation.insetInner), size: s2) && layout.lastLineSize == s2 && layout.size == CGSize(width: max(first.rect.width, last.rect.width), height: last.rect.maxY))
                }
            }
        }

        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(41)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let attr = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .builtin("👍"), count: 2, chosenOrder: nil)], recentPeers: [], topPeers: [])
        func photoEntry(_ id: Int32, caption: String, reacted: Bool, group: MessageGroupInfo? = nil) -> ChatHistoryEntry {
            let img = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(id)), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: Int64(id)), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let m = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, timestamp: 1_800_000_000 + id, flags: [.Incoming], author: peer, text: caption, attributes: reacted ? [attr] : [], media: [img], peers: SimpleDictionary([peer.id: peer]))
            return .MessageEntry(m, m.index, true, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        func row(_ entry: ChatHistoryEntry) throws -> ChatCompactMediaItem {
            let item = try XCTUnwrap(prepareRows([entry], interaction: interaction).first as? ChatCompactMediaItem)
            _ = item.makeSize(460, oldWidth: 0); return item
        }
        let album = MessageGroupInfo(stableId: 77)
        let mediaCases: [(ChatHistoryEntry, ChatHistoryEntry)] = [
            (photoEntry(1, caption: "", reacted: false), photoEntry(1, caption: "", reacted: true)),
            (photoEntry(2, caption: "Look at this", reacted: false), photoEntry(2, caption: "Look at this", reacted: true)),
            (.groupedPhotos([photoEntry(3, caption: "", reacted: false, group: album), photoEntry(4, caption: "", reacted: false, group: album)], groupInfo: album),
             .groupedPhotos([photoEntry(3, caption: "", reacted: true, group: album), photoEntry(4, caption: "", reacted: false, group: album)], groupInfo: album))
        ]
        for (plain, reacted) in mediaCases {
            let base = try row(plain), item = try row(reacted)
            let frame = try XCTUnwrap(item.reactionsFrame)
            XCTAssertTrue(base.reactionsFrame == nil && item.reactionsLayout?.reactions.flatMap { $0.avatars.map(\.id) } == [peer.id] && frame.minY >= max(item.geometry.media.maxY, item.geometry.caption?.maxY ?? 0) && frame.maxY <= item.height + 0.5 && frame.size == item.reactionsLayout?.size && item.height > base.height)
        }
    }
}
