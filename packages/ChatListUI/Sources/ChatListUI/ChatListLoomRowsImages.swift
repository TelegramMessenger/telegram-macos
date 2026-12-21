import FoundationUtils
import TelegramIconsTheme
import Cocoa
import InlineStickerLayer
import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramMediaImages
import TelegramMedia

import TelegramTheme
import TelegramUtils
import LoomAppKit

extension ChatListLoomRows {
    static let myNotesAvatar = "chatList:myNotes"
    static let hiddenAuthorAvatar = "chatList:hiddenAuthor"
    static let savedAvatar = "chatList:saved"
    static let repliesAvatar = "chatList:replies"
    static let archiveAvatar = "chatList:archive"
    private static let bannerIconPrefix = "chatList:bannerIcon:"
    private static let bannerIcons = Atomic<[String: CGImage]>(value: [:])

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

    static func dialogAvatars(_ context: any AccountContextProtocol) -> any LoomPeerAvatarSource {
        let source = RowImages(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let images = LoomPeerAvatars.make(account: context.account, fallback: source)
        source.avatars = images
        images.inlineEmoji = { [weak context] fileId, size, tint in
            guard let context else { return nil }
            return LoomAnimatedEmoji.make(fileId, size: size, tint: tint, context: context, animated: !context.isLite(.emoji))
        }
        return images
    }

    final class RowImages: LoomImageSource {
        weak var avatars: (any LoomPeerAvatarSource)?
        weak var stickers: LoomStickerFiles?
        var previewItem: ((String) -> LoomMediaImages.Item?)?
        private let account: Account
        private let fallback: LoomImageSource?
        private lazy var previewImages = LoomMediaImages(itemForKey: { [weak self] name in self?.previewItem?(name) })
        private static let listIcons: [String: (TelegramIconsTheme.Key, CGFloat)] = [
            myNotesAvatar: (.chat_my_notes, 5), hiddenAuthorAvatar: (.chat_hidden_author, 5),
            savedAvatar: (.searchSaved, 20), repliesAvatar: (.chat_replies_avatar, 22),
            archiveAvatar: (.chat_filter_archive_avatar, 20), archiveHiddenAvatar: (.chat_filter_archive_avatar, 20),
        ]
        private static let avatarName = "emoji:" + ChatListLoomRows.avatarEmojiPrefix

        init(account: Account, fallback: LoomImageSource?) {
            self.account = account
            self.fallback = fallback
        }

        func handles(_ name: String) -> Bool {
            handlesLocally(name) || fallback?.handles(name) == true
        }

        private func handlesLocally(_ name: String) -> Bool {
            name.hasPrefix(ShiftedTopicInlineMedia.imagePrefix) || name.hasPrefix(Self.avatarName) || name.hasPrefix(ChatListTimerBadge.imagePrefix) || name.hasPrefix(mediaPreviewPrefix) || name.hasPrefix(bannerIconPrefix) || Self.listIcons[name] != nil
        }

        static func inlineSticker(for id: String, stickers: LoomStickerFiles? = nil) -> (file: TelegramMediaFile, playPolicy: LottiePlayPolicy)? {
            if let file = stickers?.file(id) {
                return (file, .loop)
            }
            if id.hasPrefix("topic."), let file = topicFile(for: id) {
                return (file, .framesCount(1))
            }
            return nil
        }

        func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
            if id.hasPrefix(ShiftedTopicInlineMedia.prefix) {
                let original = String(id.dropFirst(ShiftedTopicInlineMedia.prefix.count))
                guard let media = avatars?.inlineMedia(original, size: size, tint: tint) else { return nil }
                return ShiftedTopicInlineMedia(media, size: size)
            }
            if let sticker = Self.inlineSticker(for: id, stickers: stickers) {
                let textColor = id.hasPrefix(LoomStickerFiles.prefix) ? theme.colors.text : theme.colors.accent
                return StickerInlineMedia(account: account, file: sticker.file, size: size, playPolicy: sticker.playPolicy, textColor: textColor)
            }
            if id.hasPrefix(ChatListLoomRows.avatarEmojiPrefix) {
                let rest = id.dropFirst(ChatListLoomRows.avatarEmojiPrefix.count).split(separator: ".")
                guard rest.count == 2, let decrease = Int(rest[0]), let raw = Int64(rest[1]), let peer = avatars?.peer(PeerId(raw)) else { return nil }
                return LoomPeerAvatars.inline(account: account, peer: peer, side: max(1, size.width - 3 - CGFloat(decrease)))
            }
            return fallback?.inlineMedia(id, size: size, tint: tint)
        }

        func appliesTransforms(_ name: String) -> Bool {
            name.hasPrefix(mediaPreviewPrefix) || (!handlesLocally(name) && fallback?.appliesTransforms(name) == true)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.hasPrefix(mediaPreviewPrefix) {
                return previewImages.loadImage(LoomMediaImages.name(name), size: size, scale: scale, options: options, update: update)
            }
            if handlesLocally(name) { return loadImage(name, size: size, scale: scale, update: update) }
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.hasPrefix(mediaPreviewPrefix) {
                return loadImage(name, size: size, scale: scale, options: LoomImageOptions(radius: 2), update: update)
            }
            if name.hasPrefix(ShiftedTopicInlineMedia.imagePrefix) {
                let original = "emoji:" + name.dropFirst(ShiftedTopicInlineMedia.imagePrefix.count)
                return fallback?.loadImage(original, size: size, scale: scale, update: update)
            }
            if name.hasPrefix(ChatListTimerBadge.imagePrefix) {
                let parts = name.dropFirst(ChatListTimerBadge.imagePrefix.count).split(separator: ":", maxSplits: 1)
                guard parts.count == 2, let peerId = Int64(parts[0]), size.width > 0, size.height > 0 else { return nil }
                update(nil, false)
                return avatars?.loadImage(LoomPeerAvatars.name(PeerId(peerId)), size: CGSize(width: 50, height: 50), scale: scale) { avatar, _ in
                    guard let avatar, let image = ChatListTimerBadge.blurredBackground(for: avatar, size: size) else { return }
                    update(image, false)
                }
            }
            if name.hasPrefix(bannerIconPrefix) {
                update(bannerIcons.with { $0[name] }, false)
                return nil
            }
            if let (key, inset) = Self.listIcons[name] {
                let icon = theme.icons[key]
                let palette = theme.colors
                var colors = palette.peerColors(5)
                if name == archiveAvatar || name == archiveHiddenAvatar {
                    let normal = palette.isDark && palette.parent.isMonochrome ? palette.revealAction_neutral2_background : palette.revealAction_accent_background
                    let fill = name == archiveAvatar ? normal : palette.grayForeground
                    colors = (fill, fill)
                }
                let box = NSMakeSize(size.width - inset, size.height - inset)
                let type = EmptyAvatartType.icon(colors: colors, icon: icon, iconSize: icon.backingSize.aspectFitted(box), cornerRadius: nil)
                DispatchQueue.main.async { update(renderEmptyPhoto(size, type: type, bubble: false), false) }
                return LoomImageRequest(cancel: {})
            }
            guard name.hasPrefix(RowImages.avatarName) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
            let reference = name.dropFirst(RowImages.avatarName.count)
            let inset: CGFloat
            let peer: Peer
            if reference.hasPrefix(signatureAvatarPrefix) {
                inset = 7
                peer = ChatListMessageSender.importedPeer(String(reference.dropFirst(signatureAvatarPrefix.count)))
            } else {
                let parts = reference.split(separator: ".")
                guard let last = parts.last, let id = Int64(last), let resolved = avatars?.peer(PeerId(id)) else {
                    update(nil, false)
                    return nil
                }
                inset = parts.count == 2 ? 3 + CGFloat(Int(parts[0]) ?? 0) : 7
                peer = resolved
            }
            let side = max(1, size.width - inset)
            let canvas = size
            let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil)
            let signal = peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: scale, font: .avatar(side / 3 + 3), genCap: true, synchronousLoad: false) |> map { image, animated -> (CGImage?, Bool) in
                guard let image else { return (nil, animated) }
                return (RowImages.place(image, side: side, canvas: canvas, scale: scale), animated)
            } |> deliverOnMainQueue
            let disposable = signal.start(next: { image, animated in update(image, animated) })
            return LoomImageRequest { disposable.dispose() }
        }

        static func place(_ image: CGImage, side: CGFloat, canvas: CGSize, scale: CGFloat) -> CGImage? {
            let width = Int(ceil(canvas.width * scale)), height = Int(ceil(canvas.height * scale))
            guard width > 0, height > 0, let ctx = LoomRasterSpace.context(width: width, height: height, space: deviceColorSpace) else { return nil }
            ctx.scaleBy(x: scale, y: scale)
            ctx.draw(image, in: CGRect(x: 0, y: canvas.height - 3 - side, width: side, height: side))
            return ctx.makeImage()
        }
    }

    final class ShiftedTopicInlineMedia: LoomInlineMedia {
        static let prefix = "leading-topic:"
        static let imagePrefix = "emoji:" + prefix

        let layer = CALayer()
        private let media: LoomInlineMedia

        init(_ media: LoomInlineMedia, size: CGSize) {
            self.media = media
            media.layer.frame = CGRect(origin: CGPoint(x: -5, y: 0), size: size)
            layer.addSublayer(media.layer)
        }

        func setPlayable(_ playable: Bool) {
            media.setPlayable(playable)
        }

        func hosted(in view: NSView?) {
            media.hosted(in: view)
        }
    }

    final class StickerInlineMedia: LoomInlineMedia {
        private let sticker: InlineStickerItemLayer
        private let loops: Bool

        init(account: Account, file: TelegramMediaFile, size: CGSize, playPolicy: LottiePlayPolicy, textColor: NSColor) {
            loops = playPolicy == .loop
            sticker = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, textColor: textColor)
        }

        var layer: CALayer { sticker }

        func setPlayable(_ playable: Bool) {
            sticker.isPlayable = playable && sticker.superview != nil && (!loops || !TelegramUtilsHooks.shared.isLite(.emoji))
        }

        func hosted(in view: NSView?) {
            sticker.superview = view
            if view == nil { sticker.isPlayable = false }
        }
    }

    static let liveBadgeHeight: CGFloat = generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.background).backingSize.height

    static func avatarFont(_ size: CGSize) -> NSFont {
        let points = size.width > 60 ? size.width / 2 : size.width
        return .avatar(points < 47 ? 19.5 : 22)
    }

    static func openStory(_ item: ChatListRowItem, key: String, view: LoomView?, loading: @escaping (Bool) -> Void) {
        let archive = item.peerId == nil
        guard let peerId = item.peerId ?? item.storyState?.items.first?.peer.id else { return }
        item.openStory(StoryInitialIndex(peerId: peerId, id: nil, messageId: nil, transitionSlot: { [weak view] _, _, _ in
            view?.interactionView(id: "avatar-" + key).map(ObjectIdentifier.init)
        }, setProgress: { signal in
            updateStoryOpeningProgress(signal, update: loading)
        }), !archive, archive)
    }

    static func updateStoryOpeningProgress(_ signal: Signal<Never, NoError>, update: @escaping (Bool) -> Void) {
        let show = DispatchWorkItem { update(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: show)
        let finish = {
            show.cancel()
            update(false)
        }
        let disposable = (signal |> deliverOnMainQueue).start(completed: finish)
        SetOpenStoryDisposable(ActionDisposable {
            disposable.dispose()
            Queue.mainQueue().async(finish)
        })
    }
}

extension ChatListRowItem {
    public static func namedImages(icons: TelegramIconsTheme, upright: @escaping (CGImage) -> CGImage?) -> [String: () -> CGImage?] {
        let keys: [(String, TelegramIconsTheme.Key, Bool)] = [
            ("ScrollUp", .chatScrollDown, false), ("ScrollUpActive", .chatScrollDownActive, false),
            ("OpenApps", .chatlist_apps, true), ("PinnedActive", .pinnedImageSelected, true),
            ("MutedActive", .dialogMuteImageSelected, true), ("Secret", .secretImage, true),
            ("SecretActive", .secretImageSelected, true), ("Sending", .sendingImage, true),
            ("SendingActive", .sendingImageSelected, true), ("Sent", .outgoingMessageImage, false),
            ("SentActive", .outgoingMessageImageSelected, false), ("Read", .readMessageImage, false),
            ("ReadActive", .readMessageImageSelected, false), ("Failed", .errorImage, true),
            ("FailedActive", .errorImageSelected, true), ("Mention", .chatListMention, false),
            ("MentionActive", .chatListMentionActive, false), ("Reaction", .reactions_badge, false),
            ("ReactionActive", .reactions_badge_active, false), ("MentionArchived", .chatListMentionArchived, false),
            ("MentionArchivedActive", .chatListMentionArchivedActive, false), ("ReactionArchived", .reactions_badge_archive, false),
            ("ReactionArchivedActive", .reactions_badge_archive_active, false), ("Poll", .chatListPollBadge, false),
            ("PollActive", .chatListPollBadgeActive, false), ("PollArchived", .chatListPollBadgeArchived, false),
            ("PollArchivedActive", .chatListPollBadgeArchivedActive, false), ("StarActive", .avatar_star_badge_active, false),
            ("TopicArrow", .chatlist_arrow, false), ("TopicArrowActive", .chatlist_arrow_active, false),
            ("StoryReply", .story_chatlist_reply, false), ("StoryReplyActive", .story_chatlist_reply_active, false),
            ("PreviewPlay", .chat_list_thumb_play, false), ("TopicClosed", .chatlist_forum_closed_topic, true),
            ("TopicClosedActive", .chatlist_forum_closed_topic_active, true), ("NoticeNext", .generalNext, false),
            ("NoticeClose", .modalClose, false),
        ]
        var images: [String: () -> CGImage?] = [
            "icon.chatListAssistant": { ChatListBadgeTemplates.assistant },
            "icon.chatListGram": { ChatListBadgeTemplates.gram },
            "icon.chatListGramStar": { ChatListBadgeTemplates.gramStar },
            "icon.chatListLive": { generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.background) },
            "icon.chatListLiveActive": { generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.accent) },
            "icon.chatListCommunityDropdown": { ChatListLoomRows.communityDropdownImage(palette: theme.colors) },
        ]
        for (name, key, flip) in keys {
            images["icon.chatList" + name] = { flip ? upright(icons[key]) : icons[key] }
        }
        return images
    }
}
