import Colors
import Foundation
import ChatHistoryModel
import ColorPalette
import InputDataUI
import LoomUI
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import PlatformServices
import ThemeSettings
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testAvailableReactions() -> AvailableReactions {
        func media(_ id: Int64, _ resource: TelegramMediaResource, _ mime: String) -> TelegramMediaFile {
            makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), resource: resource, mimeType: mime, size: nil, attributes: [])
        }
        let icons: [(String, PlatformColor)] = [("NSAddTemplate", PlatformColor(0x007aff)), ("NSBookmarksTemplate", PlatformColor(0xff3b30)), ("NSActionTemplate", PlatformColor(0xff9500)), ("NSGoRightTemplate", PlatformColor(0xffcc00)), ("NSRefreshTemplate", PlatformColor(0xaf52de))]
        return AvailableReactions(hash: 1, reactions: ["👍", "❤", "🔥", "😁", "🎉"].enumerated().map { i, emoji in
            let base = Int64(9_100_000 + i * 10), f = { media(base + $0, LocalFileMediaResource(fileId: base + $0), "image/webp") }, ic = { media(base + $0, LocalBundleResource(name: icons[i].0, ext: "", color: icons[i].1), "bundle/jpeg") }
            return AvailableReactions.Reaction(isEnabled: true, isPremium: false, value: .builtin(emoji), title: emoji, staticIcon: ic(0), appearAnimation: f(1), selectAnimation: ic(2), activateAnimation: f(3), effectAnimation: f(4), aroundAnimation: nil, centerAnimation: nil)
        })
    }

    func testReactionsAndTheEffectMarkDrawTheirPicturesFromFrames() throws {
        let previous = FrameSource.shared, stub = ChatLoomTextBubbleTests.StubFrameSource()
        defer { FrameSource.install(previous) }
        FrameSource.install(stub)
        try cardContext { context, peer, interaction in
            let icon = localTestFile(9_200_001, mime: "image/webp", attributes: []), mark = localTestFile(9_200_002, mime: "image/webp", attributes: [])
            context.reactions.installAvailable(AvailableReactions(hash: 2, reactions: [AvailableReactions.Reaction(isEnabled: true, isPremium: false, value: .builtin("👍"), title: "👍", staticIcon: icon, appearAnimation: icon, selectAnimation: icon, activateAnimation: icon, effectAnimation: icon, aroundAnimation: nil, centerAnimation: nil)]))
            let attribute = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .builtin("👍"), count: 2, chosenOrder: nil)], recentPeers: [], topPeers: [])
            let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, text: "Test", attributes: [attribute], peers: EngineSimpleDictionary([peer.id: peer]))
            let item = try XCTUnwrap(prepareRows([bubbleTestEntry(message)], interaction: interaction).first as? ChatCompactTextItem), layout = try XCTUnwrap(item.reactionsLayout)
            let images = ChatLoomBubbleImages()
            _ = images.inlineEmoji.attach(context: context, fallback: nil)
            images.beginScope()
            defer { _ = images.endScope() }
            guard case let .record(chip) = ChatLoomDrawnReactions.presentation(layout, frame: .zero, images: images).asList?.first else { return XCTFail("Missing reaction") }
            XCTAssertEqual(chip["emoji"]?.asString, "frames:fs_1:still:rate=30:tint")
            XCTAssertEqual(chip["fallback"]?.asString, "👍")
            let effect = ChatLoomDrawnRowChrome.Badge(region: .effect, frame: CGRect(x: 0, y: 0, width: 12, height: 12), artwork: .effect(file: mark, fallback: "🎉"))
            guard case let .record(badge) = effect.value(key: 1, account: context.account, images: images) else { return XCTFail("Missing effect") }
            XCTAssertEqual(badge["emoji"]?.asString, "frames:fs_2:still:rate=30:tint")
            XCTAssertEqual(stub.descriptors.map(\.contentId), ["emoji/9200001", "emoji/9200002"])
        }
    }

    func testListModeReactionsForTextPhotosAndAlbums() throws {
        let context = try sharedCardAccount()
        context.reactions.installAvailable(testAvailableReactions())
        let me = user(context.peerId, name: "Me")
        let others = [user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(31)), name: "Alice"), user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(32)), name: "Bob")]
        let group = makeChatTestGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(30)), title: "Group", participantCount: 3)
        run(context.account.postbox) { $0.updatePeersInternal([me, group] + others, update: { _, u in u }) }

        let previousTheme = theme
        defer { telegramUpdateTheme(previousTheme, animated: false) }
        let peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([group.id: group, me.id: me, others[0].id: others[0], others[1].id: others[1]])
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
                let m = makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: group.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000 + id * 60, flags: incoming ? [.Incoming] : [], author: author, text: "Message \(id)", attributes: [ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: reactions, recentPeers: recent, topPeers: [])], peers: peers)
                return .MessageEntry(m, m.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            }
            let rows = prepareRows(entries, interaction: interaction)
            let items = rows.compactMap { $0 as? ChatCompactTextItem }
            XCTAssertEqual(items.count, entries.count)
            let (list, window) = try UITestBootstrap.historyList(context, size: CGSize(width: 520, height: 900), rows: Array(rows.reversed()))
            defer { window.close() }
            window.showChanges()
            for item in items {
                let id = try XCTUnwrap(item.message?.id.id), layout = try XCTUnwrap(item.reactionsLayout)
                let expected = Set(layout.reactions.map { "reaction-" + ChatLoomDrawnReactions.id($0.value.value) })
                let key = list.key(for: item), row = try XCTUnwrap(list.realizedRowElement(key: key)), rowRect = try XCTUnwrap(list.realizedRowRect(key: key))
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

        let peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(41)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let attr = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .builtin("👍"), count: 2, chosenOrder: nil)], recentPeers: [], topPeers: [])
        func photoEntry(_ id: Int32, caption: String, reacted: Bool, group: EngineMessage.GroupInfo? = nil) -> ChatHistoryEntry {
            let img = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: Int64(id)), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: Int64(id)), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let m = makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, timestamp: 1_800_000_000 + id, flags: [.Incoming], author: peer, text: caption, attributes: reacted ? [attr] : [], media: [img], peers: EngineSimpleDictionary([peer.id: peer]))
            return .MessageEntry(m, m.index, true, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        func row(_ entry: ChatHistoryEntry) throws -> ChatCompactMediaItem {
            let item = try XCTUnwrap(prepareRows([entry], interaction: interaction).first as? ChatCompactMediaItem)
            _ = item.makeSize(460, oldWidth: 0); return item
        }
        let album = EngineMessage.GroupInfo(stableId: 77)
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

    func testCardsKeepTheirContentAndMakeRoomForReactionsInBothModes() throws {
        try cardContext { context, peer, interaction in
            context.reactions.installAvailable(testAvailableReactions())
            let options = ["Yes", "No"].enumerated().map { TelegramMediaPollOption(text: $1, entities: [], opaqueIdentifier: Data([UInt8($0)]), date: nil, addedBy: nil) }
            let cards: [(String, EngineRawMedia)] = [
                ("poll", TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Shall we?", textEntities: [], options: options, correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)),
                ("todo", TelegramMediaTodo(flags: [], text: "Trip", textEntities: [], items: [.init(text: "Book", entities: [], id: 1)], completions: [])),
                ("contact", TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: nil)),
                ("call", TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: .busy, duration: nil, isVideo: false))),
                ("giveaway", TelegramMediaGiveaway(flags: [], channelPeerIds: [peer.id], countries: [], quantity: 3, prize: .premium(months: 3), untilDate: 1_900_000_000, prizeDescription: nil))
            ]
            let reactions = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: ["👍", "❤", "🔥", "😁", "🎉"].map { .init(value: .builtin($0), count: 2, chosenOrder: nil) }, recentPeers: [], topPeers: [])
            let buttons = ReplyMarkupMessageAttribute(rows: [.init(buttons: [.init(title: "Open", titleWhenForwarded: nil, action: .url("https://example.com"), style: nil)])], flags: [.inline], placeholder: nil)
            for render: ChatItemRenderType in [.bubble, .list] {
                for (name, media) in cards {
                    for width: CGFloat in [260, 460, 900] {
                        for extra in [[], [buttons]] as [[EngineMessage.Attribute]] {
                            func row(_ attributes: [EngineMessage.Attribute]) throws -> ChatCompactCardItem {
                                let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, attributes: attributes, media: [media], peers: EngineSimpleDictionary([peer.id: peer]))
                                let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                                let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: width, height: 0), entry: entry, interaction: interaction, presentation: theme), name)
                                _ = item.makeSize(width, oldWidth: 0)
                                return item
                            }
                            let label = "\(name) \(render) \(width) \(extra.count)"
                            let plain = try row(extra), item = try row(extra + [reactions])
                            let geometry = try XCTUnwrap(item.geometry, label)
                            let frame = try XCTUnwrap(item.reactionsFrame(geometry), label)
                            XCTAssertNotNil(plain.drawnBubble(width: width, textOffset: 0, backingScale: 2), label)
                            let drawn = try XCTUnwrap(item.drawnBubble(width: width, textOffset: 0, backingScale: 2), label)
                            XCTAssertTrue(frame.width > 0 && frame.height > 0, label)
                            XCTAssertGreaterThanOrEqual(frame.minY, geometry.contentFrame.maxY, label)
                            XCTAssertGreaterThan(item.height, plain.height, label)
                            XCTAssertLessThanOrEqual(frame.maxY, item.height + 0.5, label)
                            let shown = drawn.extras.anchors.filter { $0.id.hasPrefix("markup:") }.map(\.frame)
                            if render == .list {
                                XCTAssertGreaterThanOrEqual(item.height - plain.height, frame.height, label)
                                XCTAssertEqual(shown.count, extra.count, label)
                                XCTAssertTrue(shown.allSatisfy { $0.minY >= frame.maxY && $0.maxY <= item.height + 0.5 }, label)
                            }
                        }
                    }
                }
            }
        }
    }
}

extension ChatHistoryMediaModeTests {
    func testListModeKeyboardStandsBelowReactions() throws {
        let context = try sharedCardAccount()
        context.reactions.installAvailable(testAvailableReactions())
        let previousTheme = theme
        defer { telegramUpdateTheme(previousTheme, animated: false) }
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), animated: false)
        let peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(43)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let button = ReplyMarkupButton(title: "Open", titleWhenForwarded: nil, action: .url("https://example.com"), style: nil)
        let attributes: [EngineMessage.Attribute] = [ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .builtin("👍"), count: 2, chosenOrder: nil)], recentPeers: [], topPeers: []),
                                              ReplyMarkupMessageAttribute(rows: [.init(buttons: [button])], flags: [.inline], placeholder: nil)]
        let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 8), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: 8), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let entries: [ChatHistoryEntry] = [("Text", [EngineRawMedia]()), ("", [image]), ("Caption", [image])].enumerated().map { i, spec in
            let m = makeChatTestMessage(stableId: UInt32(80 + i), id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(80 + i)), timestamp: 1_800_000_000 + Int32(i), flags: [.Incoming], author: peer, text: spec.0, attributes: attributes, media: spec.1, peers: EngineSimpleDictionary([peer.id: peer]))
            return .MessageEntry(m, m.index, true, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        let rows = prepareRows(entries, interaction: interaction)
        let (list, window) = try UITestBootstrap.historyList(context, size: CGSize(width: 520, height: 1800), rows: Array(rows.reversed()))
        defer { window.close() }
        window.showChanges()
        var checked = 0
        for item in rows {
            guard item is ChatCompactTextItem || item is ChatCompactMediaItem else { continue }
            let key = list.key(for: item), row = try XCTUnwrap(list.realizedRowElement(key: key))
            var reactions: CGRect?, buttons: CGRect?
            row.forEachDescendant { el in
                guard list.view.isRendered(el) else { return }
                if el.style.id.hasPrefix("reaction-") { reactions = list.view.rect(of: el) }
                if el.style.id.hasSuffix("mk0_0") { buttons = list.view.rect(of: el) }
            }
            let below = try XCTUnwrap(reactions), keyboard = try XCTUnwrap(buttons)
            XCTAssertGreaterThanOrEqual(keyboard.minY, below.maxY, "\(type(of: item)) \(checked)")
            checked += 1
        }
        XCTAssertEqual(checked, entries.count)
    }
}
