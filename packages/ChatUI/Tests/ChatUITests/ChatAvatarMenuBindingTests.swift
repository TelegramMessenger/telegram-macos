import InputDataUI
import XCTest
import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import Postbox
import TelegramCore
import ChatModeTypes
import ChatDrawnRows
import ChatHistoryModel
import LoomUI
import TelegramTheme
import TelegramUtils
@testable import ChatUI

final class ChatAvatarMenuBindingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private let account = NSObject()
    private let interaction = NSObject()

    private func photo(_ id: Int64 = 1, hasVideo: Bool = false) -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 36, height: 36), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: hasVideo)
    }

    private func channel(_ id: Int64 = 3, rights: TelegramChatAdminRightsFlags = [.canBanUsers], flags: TelegramChannelFlags = [], status: TelegramChannelParticipationStatus = .member, info: TelegramChannelInfo = .group(.init(flags: [])), title: String = "Group", photo: [TelegramMediaImageRepresentation] = [], boostLevel: Int32? = nil) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: title, username: nil, photo: photo, creationDate: 0, version: 0, participationStatus: status, info: info, flags: flags, restrictionInfo: nil, adminRights: rights.isEmpty ? nil : TelegramChatAdminRights(rights: rights), bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: boostLevel, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(title: String = "Group", photo: [TelegramMediaImageRepresentation] = [], participantCount: Int = 10) -> TelegramGroup {
        makeChatTestGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(3)), title: title, photo: photo, participantCount: participantCount)
    }

    private func context(author: Int64 = 2, row: Int = 1, message: Int32 = 1, account: NSObject? = nil, interaction: NSObject? = nil, chat: Peer? = nil, includeChat: Bool = true, mode: ChatMode = .history, thread: Int64? = nil, stories: Bool = false, premiumVideo: Bool = false) -> ChatAvatarContextMenu.MenuContext {
        let peer = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(author)), firstName: "Author", photo: premiumVideo ? [photo(hasVideo: true)] : [], flags: premiumVideo ? [.isPremium] : [])
        let resolved = chat ?? channel()
        return .init(account: ObjectIdentifier(account ?? self.account), interaction: ObjectIdentifier(interaction ?? self.interaction), chatPeerId: resolved.id, threadId: thread, mode: mode, rowId: AnyHashable(row), messageId: MessageId(peerId: resolved.id, namespace: Namespaces.Message.Cloud, id: message), peer: peer, chatPeer: includeChat ? .init(resolved) : nil, hasStories: stories)
    }

    private func factory(_ action: @escaping (String) -> Void) -> () -> LoomMenuHost? {
        {
            let menu = LoomMenuHost()
            menu.items = ["Open Profile", "Send Message", "Mention", "Restrict", "Ban"].map { name in ContextMenuItem(name, handler: { action(name) }) }
            let submenu = LoomMenuHost.menu([ContextMenuItem("Nested Ban", handler: { action("Nested Ban") })])
            let parent = ContextMenuItem("Actions")
            parent.documentSubmenu = submenu
            menu.items += [parent]
            return menu
        }
    }

    private func invoke(_ menu: LoomMenuHost) {
        for item in menu.items {
            item.handler?()
            if let submenu = item.documentSubmenu { invoke(submenu) }
        }
    }

    func testSameContextAndMetadataRefreshPreserveOpenMenusAndLatestLiveness() throws {
        let binding = ChatAvatarMenuBinding()
        var calls: [String] = []
        var menuFactory = binding.update(factory { calls.append($0) }, context: context())
        let prev = try XCTUnwrap(menuFactory)
        let open = try XCTUnwrap(prev())
        menuFactory = binding.update(factory { calls.append("new " + $0) }, context: context())
        XCTAssertNotNil(prev())
        invoke(open)
        XCTAssertEqual(calls, ["Open Profile", "Send Message", "Mention", "Restrict", "Ban", "Nested Ban"])
        invoke(try XCTUnwrap(menuFactory?()))
        XCTAssertEqual(calls.count, 12); XCTAssertEqual(calls.last, "new Nested Ban")

        let chats: [(Peer, [Peer])] = [
            (channel(), [channel(title: "Renamed"), channel(photo: [photo()]), channel(boostLevel: 5), channel(rights: [.canBanUsers, .canChangeInfo]), channel(info: .group(.init(flags: [.slowModeEnabled])))]),
            (group(), [group(title: "Renamed"), group(photo: [photo()]), group(participantCount: 11)])
        ]
        for (chat, updates) in chats {
            for updated in updates {
                XCTAssertFalse(chat.isEqual(updated))
                for stories in [false, true] {
                    for video in [false, true] {
                        let b = ChatAvatarMenuBinding()
                        let captured = context(chat: chat, stories: stories, premiumVideo: video)
                        var current = captured, c: [String] = []
                        var mf = b.update(factory { c.append($0) }, context: captured, isCurrent: { current == captured })
                        let p = try XCTUnwrap(mf), m = try XCTUnwrap(p())
                        current = context(chat: updated, stories: stories, premiumVideo: video)
                        XCTAssertEqual(captured, current)
                        invoke(try XCTUnwrap(p())); invoke(m); XCTAssertEqual(c.count, 12)
                        mf = b.update(factory { c.append("new " + $0) }, context: current, isCurrent: { current == captured })
                        XCTAssertNotNil(p()); invoke(m); invoke(try XCTUnwrap(mf?()))
                        XCTAssertEqual(c.count, 24); XCTAssertEqual(c.last, "new Nested Ban")
                    }
                }
            }
        }

        let liveBinding = ChatAvatarMenuBinding()
        var prevAlive = true, curAlive = true, liveCalls: [String] = []
        let liveFactory = liveBinding.update(factory { liveCalls.append($0) }, context: context(), isCurrent: { prevAlive })
        let liveOpen = try XCTUnwrap(liveFactory?())
        prevAlive = false
        _ = liveBinding.update(factory { liveCalls.append($0) }, context: context(), isCurrent: { curAlive })
        invoke(liveOpen); XCTAssertEqual(liveCalls.count, 6)
        curAlive = false
        invoke(liveOpen); XCTAssertEqual(liveCalls.count, 6)
    }

    func testSemanticRightsCreatorLossMissingChatRemovalAndReuseInvalidateActions() throws {
        let otherAccount = NSObject(), otherInteraction = NSObject()
        let semanticReplacements = [context(author: 4), context(row: 2), context(message: 2), context(account: otherAccount), context(interaction: otherInteraction), context(chat: channel(rights: [])), context(chat: channel(4)), context(chat: group()), context(mode: .pinned), context(thread: 7), context(stories: true)]
        for replacement in semanticReplacements {
            let b = ChatAvatarMenuBinding()
            var calls: [String] = []
            var mf = b.update(factory { calls.append($0) }, context: context())
            let prev = try XCTUnwrap(mf), open = try XCTUnwrap(prev())
            mf = b.update(factory { calls.append($0) }, context: replacement)
            XCTAssertNil(prev()); invoke(open); XCTAssertTrue(calls.isEmpty)
            invoke(try XCTUnwrap(mf?())); XCTAssertEqual(calls.count, 6)
        }

        let allRights: TelegramChatAdminRightsFlags = [.canBanUsers, .canAddAdmins, .canManageRanks]
        let livePeers: [Peer] = [
            channel(rights: [.canAddAdmins, .canManageRanks]), channel(rights: [.canBanUsers, .canManageRanks]),
            channel(rights: [.canBanUsers, .canAddAdmins]), channel(rights: allRights, flags: [.isCreator]),
            channel(rights: allRights, flags: [.isMonoforum]), channel(rights: allRights, status: .left),
            channel(rights: allRights, status: .kicked), channel(rights: allRights, info: .broadcast(.init(flags: []))),
            channel(4, rights: allRights), group()
        ]
        let liveCases: [(ChatAvatarContextMenu.MenuContext, ChatAvatarContextMenu.MenuContext)] = livePeers.map {
            (context(chat: channel(rights: allRights)), context(chat: $0))
        } + [
            (context(chat: channel(rights: allRights, flags: [.isCreator])), context(chat: channel(rights: allRights))),
            (context(), context(includeChat: false))
        ]
        for (captured, next) in liveCases {
            let b = ChatAvatarMenuBinding()
            var current = captured, calls: [String] = []
            var mf = b.update(factory { calls.append($0) }, context: captured, isCurrent: { current == captured })
            let prev = try XCTUnwrap(mf), open = try XCTUnwrap(prev())
            current = next
            XCTAssertNotEqual(current, captured); XCTAssertNil(prev()); invoke(open); XCTAssertTrue(calls.isEmpty)
            mf = b.update(factory { calls.append($0) }, context: current)
            XCTAssertNil(prev()); invoke(open); XCTAssertTrue(calls.isEmpty)
            invoke(try XCTUnwrap(mf?())); XCTAssertEqual(calls.count, 6)
        }

        let b = ChatAvatarMenuBinding()
        var calls: [String] = []
        var mf = b.update(factory { calls.append("A:\($0)") })
        let oldFactory = try XCTUnwrap(mf), old = try XCTUnwrap(oldFactory())
        mf = b.update(factory { calls.append("B:\($0)") })
        XCTAssertNil(oldFactory()); invoke(old); XCTAssertTrue(calls.isEmpty)
        let cur = try XCTUnwrap(mf?())
        invoke(cur); XCTAssertEqual(calls.count, 6); XCTAssertTrue(calls.allSatisfy { $0.hasPrefix("B:") })
        mf = b.update(factory { calls.append("C:\($0)") })
        invoke(cur); XCTAssertEqual(calls.count, 6)
        let rep = try XCTUnwrap(mf?())
        rep.items[0].handler?(); XCTAssertEqual(calls.last, "C:Open Profile")
        XCTAssertNil(b.update(nil))
        invoke(rep); XCTAssertEqual(calls.count, 7)
    }
}

extension ChatHistoryMediaModeTests {
    func testInlineHistoryAndStickerMountsShareTheLoomAvatar() throws {
        UITestBootstrap.install()
        installChatDrawnRowsHooksIfNeeded()
        let context = try sharedCardAccount()
        let hooks = TelegramUtilsHooks.shared
        TelegramUtilsHooks.install(.init(isLite: { _ in true }))
        defer { TelegramUtilsHooks.install(hooks) }
        let chat = makeChatTestGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(330)), title: "Mock group", participantCount: 3)
        let photo = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 36, height: 36), resource: LocalFileMediaResource(fileId: 4100), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: true)
        let author = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(331)), firstName: "Mock author", photo: [photo], flags: [.isPremium])
        let interaction = ChatInteraction(chatLocation: .peer(chat.id), context: context)
        let stories = PeerStoryStats(totalCount: 2, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false)
        let width: CGFloat = 460, size = NSSize(width: width, height: 0)
        func entry(_ id: Int32, media: [Media] = [], withStories: Bool = false) -> ChatHistoryEntry {
            let sender = withStories ? makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(332)), firstName: "Mock author") : author
            let message = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000, flags: [.Incoming], author: sender, text: media.isEmpty ? "Mock message" : "", media: media, peers: SimpleDictionary([chat.id: chat, sender.id: sender]))
            return .MessageEntry(message, message.index, true, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(authorStoryStats: withStories ? stories : nil)))
        }
        let text = try XCTUnwrap(ChatCompactTextItem(size, entry: entry(1, withStories: true), interaction: interaction, presentation: theme, channelCommentButton: nil))
        let stickerFile = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 4101), resource: LocalFileMediaResource(fileId: 4101), mimeType: "image/webp", size: 64, attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 36, height: 36))])
        let sticker = try XCTUnwrap(ChatCompactStickerItem.make(size, entry: entry(2, media: [stickerFile]), interaction: interaction, presentation: theme))
        _ = text.makeSize(width, oldWidth: 0); XCTAssertTrue(text.textRowLayout(width: width, textOffset: 0)?.chrome?.hostedAvatars.isEmpty == false)
        _ = sticker.makeSize(width, oldWidth: 0); XCTAssertFalse(sticker.drawnChrome().hostedAvatars.isEmpty)

        let owner = ChatLoomDrawnRows(textOffset: 0), side = CGSize(width: 36, height: 36)
        owner.rowItem = { $0 == 1 ? text : sticker }
        let textControl = try XCTUnwrap(ChatLoomDrawnRowChrome.control(source: "chatchrome:avatar:1", owner: owner, size: side))
        let stickerControl = try XCTUnwrap(ChatLoomDrawnRowChrome.control(source: "chatchrome:avatar:2", owner: owner, size: side))
        let textView = try XCTUnwrap(textControl.view as? LoomView), stickerView = try XCTUnwrap(stickerControl.view as? LoomView)
        for view in [textView, stickerView] {
            XCTAssertEqual(view.frame.size, side); XCTAssertTrue(view.subviews.isEmpty)
            let image = try XCTUnwrap(view.element(id: "preview-avatar-image"))
            XCTAssertNil(view.nativeView(for: image)); XCTAssertNil(view.element(id: "preview-avatar-video"))
        }
        XCTAssertEqual(textView.rect(of: try XCTUnwrap(textView.element(id: "preview-avatar-ring"))).size, side)
        XCTAssertEqual(textView.rect(of: try XCTUnwrap(textView.element(id: "preview-avatar-image"))).size, CGSize(width: 30, height: 30))
        XCTAssertNil(stickerView.element(id: "preview-avatar-ring"))

        var opened = [MessageId](), toggled = 0
        interaction.openChatPeerStories = { message, peer, _ in XCTAssertEqual(peer, text.peer?.id); opened.append(message) }
        interaction.toggleUnderMouseMessage = { toggled += 1 }
        interaction.update(animated: false) { $0.withSelectionState() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 36), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        stickerView.setFrameOrigin(CGPoint(x: 44, y: 0))
        window.contentView?.addSubview(textView); window.contentView?.addSubview(stickerView)
        func press(_ view: LoomView) throws {
            let button = try XCTUnwrap(view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first)
            XCTAssertEqual(button.accessibilityRole(), .button); XCTAssertTrue(button.accessibilityPerformPress())
        }
        try press(textView); XCTAssertEqual(opened, [try XCTUnwrap(text.message?.id)]); XCTAssertEqual(toggled, 0)
        try press(stickerView); XCTAssertEqual(toggled, 1)
        owner.rowItem = { _ in sticker }
        textControl.update(try XCTUnwrap(textView.element(id: "preview-avatar")), theme: textView.theme, animated: false)
        XCTAssertTrue(textControl.view === textView); XCTAssertNil(textView.element(id: "preview-avatar-ring"))
        try press(textView); XCTAssertEqual(toggled, 2)
    }
}
