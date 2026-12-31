import ChatModeTypes
import Foundation
import InlineStickerLayer
import InputDataUI
import LoomApp; import LoomCore; import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources

import TelegramTheme
import TelegramUtils
import PlatformServices

extension ChatListLoomRows {
    static let myNotesAvatar = "chatList:myNotes"
    static let hiddenAuthorAvatar = "chatList:hiddenAuthor"
    static let savedAvatar = "chatList:saved"
    static let repliesAvatar = "chatList:replies"
    static let archiveAvatar = "chatList:archive"
    private static let bannerIconPrefix = "chatList:bannerIcon:"
    private static let bannerIcons = Atomic<[String: LoomPixelImage]>(value: [:])

    static func bannerIcon(_ key: String, image: LoomPixelImage) -> String {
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

    final class RowImages: LoomLayeredImageSource {
        weak var avatars: (any LoomPeerAvatarSource)?
        weak var stickers: LoomStickerFiles?
        var previewItem: ((String) -> PreviewItem?)?
        private let account: Account
        let fallback: LoomImageSource?
        private let themed = ThemedImages()
        private final class Preview {
            let media: EngineRawMedia, size: CGSize, scale: CGFloat, options: LoomImageOptions
            private let images: LoomMediaImages
            private var request: LoomImageRequest?
            let updates = SwiftSignalKit.Bag<(LoomPixelImage?, Bool) -> Void>()
            var image: LoomPixelImage?

            init(_ name: String, _ item: LoomMediaImages.Item, size: CGSize, scale: CGFloat, options: LoomImageOptions) {
                (media, self.size, self.scale, self.options) = (item.media, size, scale, options)
                images = LoomMediaImages(itemForKey: { _ in item })
                request = images.loadImage(LoomMediaImages.name(name), size: size, scale: scale, options: options) { [weak self] image, animated in
                    self?.image = image
                    self?.updates.copyItems().forEach { $0(image, animated) }
                }
            }
        }
        private var previews: [EngineMessage.Id: Preview] = [:]
        private static let listIcons: [String: (TelegramIconsTheme.Key, CGFloat)] = [
            myNotesAvatar: (.chat_my_notes, 5), hiddenAuthorAvatar: (.chat_hidden_author, 5),
            savedAvatar: (.searchSaved, 20), repliesAvatar: (.chat_replies_avatar, 22),
            archiveAvatar: (.chat_filter_archive_avatar, 20), archiveHiddenAvatar: (.chat_filter_archive_avatar, 20),
        ]
        private static let topicPrefix = "chatlist-topic:"
        private static let avatarName = "emoji:" + ChatListLoomRows.avatarEmojiPrefix

        init(account: Account, fallback: LoomImageSource?) {
            self.account = account
            self.fallback = fallback
        }

        func owns(_ name: String) -> Bool {
            name.hasPrefix(Self.topicPrefix) || name.hasPrefix(ShiftedTopicInlineMedia.imagePrefix) || name.hasPrefix(Self.avatarName) || name.hasPrefix(mediaPreviewPrefix) || name.hasPrefix(bannerIconPrefix) || Self.listIcons[name] != nil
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

        func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
            if id.hasPrefix(ShiftedTopicInlineMedia.prefix) {
                let original = String(id.dropFirst(ShiftedTopicInlineMedia.prefix.count))
                guard let media = avatars?.inlineMedia(original, size: size, tint: tint) else { return nil }
                return (media as? LoomHostedArtwork).map { ShiftedTopicInlineMedia($0, size: size) } ?? media
            }
            if let sticker = Self.inlineSticker(for: id, stickers: stickers) {
                let textColor = id.hasPrefix(LoomStickerFiles.prefix) ? theme.colors.text : theme.colors.accent
                return StickerInlineMedia(account: account, file: sticker.file, size: size, playPolicy: sticker.playPolicy, textColor: textColor)
            }
            if id.hasPrefix(ChatListLoomRows.avatarEmojiPrefix) {
                let rest = id.dropFirst(ChatListLoomRows.avatarEmojiPrefix.count).split(separator: ".")
                guard rest.count == 2, let decrease = Int(rest[0]), let raw = Int64(rest[1]), let peer = avatars?.peer(EnginePeer.Id(raw)) else { return nil }
                return LoomPeerAvatars.inline(account: account, peer: peer, side: max(1, size.width - 3 - CGFloat(decrease)))
            }
            return fallback?.inlineMedia(id, size: size, tint: tint)
        }

        func appliesTransforms(_ name: String) -> Bool {
            name.hasPrefix(mediaPreviewPrefix) || below(name)?.appliesTransforms(name) == true
        }

        func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.hasPrefix(Self.topicPrefix) {
                let parts = name.split(separator: ":", maxSplits: 5, omittingEmptySubsequences: false)
                guard parts.count == 6, let color = Int32(parts[3]) else { return nil }
                let file = TopicIcon.file(title: String(parts[5]), iconColor: color, isGeneral: parts[4] == "1")
                let signal = (file.resource as? LocalBundleResource).map { makeGeneralTopicIcon($0, scale: scale) } ?? makeTopicIcon(String(parts[5].prefix(1)), color)
                let args = TransformImageArguments(corners: options, imageSize: size, boundingSize: size, scale: scale)
                let load = (signal |> map { $0.execute(args, $0.data)?.makeImage() } |> deliverOnMainQueue).start(next: { update($0, false) })
                return LoomImageRequest { load.dispose() }
            }
            if name.hasPrefix(mediaPreviewPrefix) {
                guard let (id, item) = previewItem?(name) else { update(nil, false); return nil }
                let preview: Preview
                if let old = previews[id], item.usesSharedCache, old.media.isEqual(to: item.media),
                   old.size == size, old.scale == scale, old.options == options {
                    preview = old
                } else {
                    preview = Preview(name, item, size: size, scale: scale, options: options)
                }
                previews[id] = item.usesSharedCache ? preview : nil
                let token = preview.updates.add(update)
                update(preview.image, false)
                return LoomImageRequest { [weak self] in
                    preview.updates.remove(token)
                    guard preview.updates.isEmpty, self?.previews[id] === preview else { return }
                    DispatchQueue.main.async { [weak self, weak preview] in
                        if let preview, preview.updates.isEmpty, self?.previews[id] === preview { self?.previews[id] = nil }
                    }
                }
            }
            if name.hasPrefix(ShiftedTopicInlineMedia.imagePrefix) {
                let original = "emoji:" + name.dropFirst(ShiftedTopicInlineMedia.imagePrefix.count)
                return fallback?.loadImage(original, size: size, scale: scale, update: update)
            }
            if name.hasPrefix(bannerIconPrefix) {
                update(bannerIcons.with { $0[name] }, false)
                return nil
            }
            if let (key, inset) = Self.listIcons[name] {
                return themed.keep {
                    let icon = theme.icons[key]
                    let palette = theme.colors
                    var colors = palette.peerColors(5)
                    if name == archiveAvatar || name == archiveHiddenAvatar {
                        let normal = palette.isDark && palette.parent.isMonochrome ? palette.revealAction_neutral2_background : palette.revealAction_accent_background
                        let fill = name == archiveAvatar ? normal : palette.grayForeground
                        colors = (fill, fill)
                    }
                    let box = NSMakeSize(size.width - inset, size.height - inset)
                    let type = EmptyAvatartType.icon(colors, icon: icon, iconSize: icon.backingSize.aspectFitted(box), cornerRadius: nil)
                    DispatchQueue.main.async { update(emptyAvatarImage(size, type: type, bubble: false), false) }
                }
            }
            let reference = name.dropFirst(RowImages.avatarName.count)
            let inset: CGFloat
            let peer: EngineRawPeer
            if reference.hasPrefix(signatureAvatarPrefix) {
                inset = 7
                peer = TelegramUser.named(String(reference.dropFirst(signatureAvatarPrefix.count)))
            } else {
                let parts = reference.split(separator: ".")
                guard let last = parts.last, let id = Int64(last), let resolved = avatars?.peer(EnginePeer.Id(id)) else {
                    update(nil, false)
                    return nil
                }
                inset = parts.count == 2 ? 3 + CGFloat(Int(parts[0]) ?? 0) : 7
                peer = resolved
            }
            let side = max(1, size.width - inset)
            let canvas = size
            let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, EnginePeer(peer).namePeerColor, peerDisplayLetters(peer), nil, nil)
            return themed.keep({ [account] in
                peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: scale, font: .avatar(side / 3 + 3), genCap: true, synchronousLoad: false) |> map { image, animated in
                    (image.flatMap { RowImages.place($0, side: side, canvas: canvas, scale: scale) }, animated)
                }
            }, update: update)
        }

        static func place(_ image: LoomPixelImage, side: CGFloat, canvas: CGSize, scale: CGFloat) -> LoomPixelImage? {
            guard canvas.width > 0, canvas.height > 0, scale > 0 else { return nil }
            var drawing = LoomPictureDrawing(size: CGSize(width: ceil(canvas.width * scale) / scale, height: ceil(canvas.height * scale) / scale), scale: scale, space: deviceColorSpace)
            drawing.draw(image, in: CGRect(x: 0, y: canvas.height - 3 - side, width: side, height: side))
            return drawing.image()
        }
    }

    final class ShiftedTopicInlineMedia: LoomHostedArtwork {
        static let prefix = "leading-topic:"
        static let imagePrefix = "emoji:" + prefix

        private let media: LoomHostedArtwork

        init(_ media: LoomHostedArtwork, size: CGSize) {
            self.media = media
            super.init()
            media.layer.frame = CGRect(origin: CGPoint(x: -CGFloat(LoomSkinHost.tokens["chatRowTopicIconShift"] ?? 5), y: 0), size: size)
            layer.addSublayer(media.layer)
        }

        override func playbackChanged() { media.setPlayable(isPlayable) }
        override func hostChanged() { media.attached(to: attachedHost) }
    }

    final class StickerInlineMedia: LoomHostedArtwork {
        private let sticker: InlineStickerItemLayer
        private let loops: Bool

        init(account: Account, file: TelegramMediaFile, size: CGSize, playPolicy: LottiePlayPolicy, textColor: PlatformColor) {
            loops = playPolicy == .loop
            sticker = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, textColor: textColor)
            super.init(sticker)
        }

        override func playbackChanged() {
            sticker.isPlayable = isPlayable && sticker.superview != nil && (!loops || !isLite(.emoji))
        }

        override func hostChanged() {
            sticker.superview = host
            if host == nil { sticker.isPlayable = false }
        }
    }

    static let liveBadgeHeight: CGFloat = generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.background).backingSize.height

    static func avatarFont(_ size: CGSize) -> LoomFont {
        let points = size.width > 60 ? size.width / 2 : size.width
        return .avatar(points < 47 ? 19.5 : 22)
    }

    static func openStory(_ item: ChatListRowItem, key: String, view: LoomView?, loading: @escaping (Bool) -> Void, unavailable: @escaping () -> Void) {
        let archive = item.peerId == nil
        guard let peerId = item.peerId ?? item.storyState?.items.first?.peer.id else { return }
        item.openStory(StoryInitialIndex(peerId: peerId, id: nil, messageId: nil, transitionSlot: { [weak view] _, _, _ in
            view?.interactionView(id: "avatar-" + key).map(ObjectIdentifier.init)
        }, setProgress: { signal in
            trackStoryOpening(signal, update: loading)
        }, unavailable: unavailable), !archive, archive)
    }
}

extension ChatListRowItem {
    public static func namedImages(icons: TelegramIconsTheme) -> [String: () -> LoomPixelImage?] {
        let keys: [(String, TelegramIconsTheme.Key, Bool)] = [
            ("ScrollUp", .chatScrollDown, false), ("ScrollUpActive", .chatScrollDownActive, false),
            ("OpenApps", .chatlist_apps, true), ("PinnedActive", .pinnedImageSelected, true),
            ("MutedActive", .dialogMuteImageSelected, false), ("Secret", .secretImage, true),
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
        var images: [String: () -> LoomPixelImage?] = [
            "icon.chatListAssistant": { ChatListBadgeTemplates.assistant },
            "icon.chatListGram": { ChatListBadgeTemplates.gram },
            "icon.chatListGramStar": { ChatListBadgeTemplates.gramStar },
            "icon.chatListLive": { generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.background) },
            "icon.chatListLiveActive": { generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.accent) },
            "icon.chatListCommunityDropdown": { ChatListLoomRows.communityDropdownImage(palette: theme.colors) },
        ]
        for (name, key, flip) in keys {
            images["icon.chatList" + name] = { flip ? TelegramLoomImages.flipped(icons[key]) : icons[key] }
        }
        return images
    }
}
