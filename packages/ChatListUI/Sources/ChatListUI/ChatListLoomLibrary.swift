import Cocoa
import FoundationUtils
import TGUIKit
import Postbox
import TelegramCore
import DateUtils
import SwiftSignalKit
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import MessageUtils
import MessageTextUtils
import HiddenChats
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI
import TelegramIconsTheme

public enum ChatListLoomLibrary {
    public struct Screen {
        public let libraries: LoomLibraries
        public let images: LoomPeerAvatars
    }

    static let myNotesAvatar = "chatList:myNotes"
    static let hiddenAuthorAvatar = "chatList:hiddenAuthor"
    static let savedAvatar = "chatList:saved"
    static let repliesAvatar = "chatList:replies"
    static let archiveAvatar = "chatList:archive"
    static let bannerIconPrefix = "chatList:bannerIcon:"
    static let bannerIcons = Atomic<[String: CGImage]>(value: [:])

    static func bannerIcon(_ key: String, image: CGImage) -> String {
        let name = bannerIconPrefix + key + ":\(ObjectIdentifier(image).hashValue)"
        _ = bannerIcons.modify { current in
            var next = current.count > 16 ? [:] : current
            next[name] = image
            return next
        }
        return name
    }
    static let archiveHiddenAvatar = "chatList:archiveHidden"

    public static func make(context: any AccountContextProtocol) -> Screen {
        let avatars = avatars(context: context)
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("chatList.saved") { _, _, update in
            let view = combineLatest(chatListViewForLocation(chatListLocation: .savedMessagesChats(peerId: context.peerId), location: .Initial(0, nil), filter: nil, account: context.account), HiddenChatsContext.context(for: context.account).visibility) |> deliverOnPrepareQueue |> map { view, visibility -> ([Peer], Value) in
                let items = Array(visibility.apply(to: view.list).items.reversed())
                let records = items.map {
                    savedRecord(peer: $0.renderedPeer.peer?._asPeer(), peerId: $0.renderedPeer.peerId, messages: $0.messages.map { $0._asMessage() }, renderedPeer: $0.renderedPeer, pinned: $0.chatListIndex.pinningIndex != nil, muted: $0.isMuted, context: context, canUnhide: visibility.isPrivate)
                }
                return (items.compactMap { $0.renderedPeer.peer?._asPeer() }, .record(["ready": .bool(true), "items": .list(records)]))
            } |> deliverOnMainQueue
            let disposable = view.start(next: { peers, value in
                avatars.update(peers)
                update(value)
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("chatList.openSaved") { args, _ in
            guard let threadId = args.first.flatMap({ Int64($0.text) }) else { return }
            openSaved(threadId: threadId, context: context)
        }
        return Screen(libraries: libraries, images: avatars)
    }

    public static func avatars(context: any AccountContextProtocol) -> LoomPeerAvatars {
        LoomPeerAvatars(account: context.account, fallback: SavedAvatars())
    }

    public static func savedRecord(peer: Peer?, peerId: PeerId, messages: [Message], renderedPeer: EngineRenderedPeer, pinned: Bool, muted: Bool, context: any AccountContextProtocol, canUnhide: Bool = false) -> Value {
        let message = messages.first
        let title: String
        let avatar: String
        if let peer = peer, peer.id == context.peerId {
            title = L.peer.myNotes
            avatar = myNotesAvatar
        } else if let peer = peer, peer.id.isAnonymousSavedMessages {
            title = peer.displayTitle
            avatar = hiddenAuthorAvatar
        } else {
            title = peer?.displayTitle ?? ""
            avatar = LoomPeerAvatars.name(peerId)
        }
        var date = ""
        if let message = message {
            date = DateUtils.string(forMessageListDate: Int32(clamping: Int64(TimeInterval(message.timestamp) - context.timeDifference)))
        }
        let text = chatListText(account: context.account, for: message, messagesCount: messages.count, renderedPeer: renderedPeer, draft: nil, folder: false, applyUserName: false, isPremium: context.isPremium).previewPrefix(lines: 2).trimmed.string
        return .record([
            "id": .string(String(peerId.toInt64())),
            "peerId": .string(String(peerId.toInt64())),
            "threadId": message?.threadId.map { .string(String($0)) } ?? .null,
            "title": .string(title),
            "avatar": .string(avatar),
            "text": .string(text),
            "date": .string(date),
            "pinned": .bool(pinned),
            "muted": .bool(muted),
            "canUnhide": .bool(canUnhide),
            "isMyNotes": .bool(peerId == context.peerId),
        ])
    }

    static func openSaved(threadId: Int64, context: any AccountContextProtocol) {
        let messageId = makeThreadIdMessageId(peerId: context.peerId, threadId: threadId)
        let threadMessage = ChatReplyThreadMessage(peerId: context.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
        if let controller = AppActions.perform(.chatListMakeChatAdditionControllerWithMode, context, (.thread(threadMessage), .thread(mode: .savedMessages(origin: messageId)))) {
            context.bindings.rootNavigation().push(controller)
        }
    }

    final class RowImages: LoomImageSource {
        private let saved = SavedAvatars()

        func handles(_ name: String) -> Bool {
            name.hasPrefix(ChatListLoomLibrary.bannerIconPrefix) || saved.handles(name) || name == ChatListLoomLibrary.savedAvatar || name == ChatListLoomLibrary.repliesAvatar || name == ChatListLoomLibrary.archiveAvatar || name == ChatListLoomLibrary.archiveHiddenAvatar
        }

        private func archive(_ name: String, size: CGSize) -> EmptyAvatartType {
            let palette = theme.colors
            let visible = palette.isDark && palette.parent.isMonochrome ? palette.revealAction_neutral2_background : palette.revealAction_accent_background
            let color = name == ChatListLoomLibrary.archiveAvatar ? visible : palette.grayForeground
            let icon = theme.icons.chat_filter_archive_avatar
            return .icon(colors: (color, color), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(size.width - 20, size.height - 20)), cornerRadius: nil)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if saved.handles(name) {
                return saved.loadImage(name, size: size, scale: scale, update: update)
            }
            if name.hasPrefix(ChatListLoomLibrary.bannerIconPrefix) {
                update(ChatListLoomLibrary.bannerIcons.with { $0[name] }, false)
                return nil
            }
            let saved = name == ChatListLoomLibrary.savedAvatar
            let icon = saved ? theme.icons.searchSaved : theme.icons.chat_replies_avatar
            let inset: CGFloat = saved ? 20 : 22
            let isArchive = name == ChatListLoomLibrary.archiveAvatar || name == ChatListLoomLibrary.archiveHiddenAvatar
            let type: EmptyAvatartType = isArchive ? archive(name, size: size) : .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(size.width - inset, size.height - inset)), cornerRadius: nil)
            let disposable = (generateEmptyPhoto(size, type: type, bubble: false) |> deliverOnMainQueue).start(next: { image in
                update(image, false)
            })
            return LoomImageRequest(cancel: { disposable.dispose() })
        }
    }

    public static func namedImages(icons: TelegramIconsTheme, upright: @escaping (CGImage) -> CGImage?) -> [String: () -> CGImage?] {
        func read(_ sent: CGImage, _ read: CGImage) -> CGImage? {
            let size = NSMakeSize(sent.backingSize.width + 4, max(sent.backingSize.height, read.backingSize.height))
            return generateImage(size, contextGenerator: { size, ctx in
                ctx.clear(NSRect(origin: .zero, size: size))
                ctx.draw(sent, in: NSMakeRect(0, 0, sent.backingSize.width, sent.backingSize.height))
                ctx.draw(read, in: NSMakeRect(4, 0, read.backingSize.width, read.backingSize.height))
            }).flatMap(upright)
        }
        return [
            "icon.chatListOpenApps": { upright(icons.chatlist_apps) },
            "icon.chatListPinnedActive": { upright(icons.pinnedImageSelected) },
            "icon.chatListMutedActive": { upright(icons.dialogMuteImageSelected) },
            "icon.chatListSecret": { upright(icons.secretImage) },
            "icon.chatListSecretActive": { upright(icons.secretImageSelected) },
            "icon.chatListSending": { upright(icons.sendingImage) },
            "icon.chatListSendingActive": { upright(icons.sendingImageSelected) },
            "icon.chatListSent": { upright(icons.outgoingMessageImage) },
            "icon.chatListSentActive": { upright(icons.outgoingMessageImageSelected) },
            "icon.chatListRead": { read(icons.outgoingMessageImage, icons.readMessageImage) },
            "icon.chatListReadActive": { read(icons.outgoingMessageImageSelected, icons.readMessageImageSelected) },
            "icon.chatListFailed": { upright(icons.errorImage) },
            "icon.chatListFailedActive": { upright(icons.errorImageSelected) },
            "icon.chatListMention": { icons.chatListMention },
            "icon.chatListMentionActive": { icons.chatListMentionActive },
            "icon.chatListReaction": { icons.reactions_badge },
            "icon.chatListReactionActive": { icons.reactions_badge_active },
            "icon.chatListMentionArchived": { icons.chatListMentionArchived },
            "icon.chatListMentionArchivedActive": { icons.chatListMentionArchivedActive },
            "icon.chatListReactionArchived": { icons.reactions_badge_archive },
            "icon.chatListReactionArchivedActive": { icons.reactions_badge_archive_active },
            "icon.chatListPoll": { icons.chatListPollBadge },
            "icon.chatListPollActive": { icons.chatListPollBadgeActive },
            "icon.chatListPollArchived": { icons.chatListPollBadgeArchived },
            "icon.chatListPollArchivedActive": { icons.chatListPollBadgeArchivedActive },
            "icon.chatListAssistant": { chatListAssistantBadgeIcon(highlighted: false, muted: false) },
            "icon.chatListAssistantMuted": { chatListAssistantBadgeIcon(highlighted: false, muted: true) },
            "icon.chatListAssistantActive": { chatListAssistantBadgeIcon(highlighted: true, muted: false) },
            "icon.chatListGram": { chatListGramBadgeIcon(highlighted: false, muted: false) },
            "icon.chatListGramMuted": { chatListGramBadgeIcon(highlighted: false, muted: true) },
            "icon.chatListGramActive": { chatListGramBadgeIcon(highlighted: true, muted: false) },
            "icon.chatListLive": { generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.background) },
            "icon.chatListLiveActive": { generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.accent) },
            "icon.chatListStar": { icons.avatar_star_badge },
            "icon.chatListStarActive": { icons.avatar_star_badge_active },
            "icon.chatListTopicArrow": { icons.chatlist_arrow },
            "icon.chatListTopicArrowActive": { icons.chatlist_arrow_active },
            "icon.chatListStoryReply": { icons.story_chatlist_reply },
            "icon.chatListStoryReplyActive": { icons.story_chatlist_reply_active },
            "icon.chatListCommunityDropdown": { ChatListLoomRows.communityDropdownImage(palette: theme.colors) },
            "icon.chatListPreviewPlay": { icons.chat_list_thumb_play },
            "icon.chatListTopicClosed": { upright(icons.chatlist_forum_closed_topic) },
            "icon.chatListTopicClosedActive": { upright(icons.chatlist_forum_closed_topic_active) },
            "icon.chatListOnline": { icons.hintPeerActive },
            "icon.chatListOnlineActive": { icons.hintPeerActiveSelected },
            "icon.chatListArchiveCollapsed": { TelegramThemeHooks.shared.image(.iconFilterArchive).precomposed(theme.colors.grayText) },
            "icon.chatListForumTopicTag": {
                let fill = theme.colors.isDark ? NSColor(white: 1, alpha: 0.1) : theme.colors.grayBackground
                return TelegramThemeHooks.shared.image(.iconSavedMessagesPremiumTag).precomposed(fill)
            },
            "icon.chatListForumTopicTagSelected": { TelegramThemeHooks.shared.image(.iconSavedMessagesPremiumTag).precomposed(theme.colors.accent) },
            "icon.chatListArchiveChevron": { TelegramThemeHooks.shared.image(.iconPeerMusicChevron).precomposed(theme.colors.grayText) },
            "icon.chatListBannerClose": { TelegramThemeHooks.shared.image(.iconVoiceChatTooltipClose).precomposed(theme.colors.grayIcon) },
            "icon.chatListNoticeNext": { icons.generalNext },
            "icon.chatListNoticeClose": { icons.modalClose },
        ]
    }

    final class SavedAvatars: LoomImageSource {
        func handles(_ name: String) -> Bool {
            name == ChatListLoomLibrary.myNotesAvatar || name == ChatListLoomLibrary.hiddenAuthorAvatar
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            let icon = name == ChatListLoomLibrary.myNotesAvatar ? theme.icons.chat_my_notes : theme.icons.chat_hidden_author
            let type: EmptyAvatartType = .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(size.width - 5, size.height - 5)), cornerRadius: nil)
            let disposable = (generateEmptyPhoto(size, type: type, bubble: false) |> deliverOnMainQueue).start(next: { image in
                update(image, false)
            })
            return LoomImageRequest(cancel: { disposable.dispose() })
        }
    }
}
