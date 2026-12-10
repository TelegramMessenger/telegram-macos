import AvatarUI
import Cocoa
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import TelegramTheme
import TelegramUtils
import TGUIKit

extension ChatListLoomRows {
    final class RowImages: LoomImageSource {
        weak var avatars: LoomPeerAvatars?
        var previewItem: ((String) -> LoomMediaImages.Item?)?
        private let account: Account
        private let rows = ChatListLoomLibrary.RowImages()
        private let fallback: LoomImageSource?
        private lazy var previewImages = LoomMediaImages(itemForKey: { [weak self] name in self?.previewItem?(name) })
        private let timerPlaceholders = NSCache<NSString, CGImage>()
        private static let avatarName = "emoji:" + ChatListLoomRows.avatarEmojiPrefix
        private static let birthdayAvatarMaskName = "chatlist-birthday-avatar-mask"
        private static let birthdayAvatarMasks: [CGFloat: CGImage] = [1, 2].reduce(into: [:]) { masks, scale in masks[scale] = birthdayAvatarMask(scale: scale) }

        init(account: Account, fallback: LoomImageSource?) {
            self.account = account
            self.fallback = fallback
        }

        func handles(_ name: String) -> Bool {
            handlesLocally(name) || fallback?.handles(name) == true
        }

        private func handlesLocally(_ name: String) -> Bool {
            name == Self.birthdayAvatarMaskName || name.hasPrefix(ChatListTopicBlock.prefix) ||
                name.hasPrefix(ShiftedTopicInlineMedia.imagePrefix) || name.hasPrefix(Self.avatarName) || name.hasPrefix(ChatListTimerBadge.imagePrefix) || name.hasPrefix(mediaPreviewPrefix) || rows.handles(name)
        }

        static func inlineSticker(for id: String) -> (file: TelegramMediaFile, playPolicy: LottiePlayPolicy)? {
            if id.hasPrefix(AuctionGiftFiles.prefix), let file = AuctionGiftFiles.file(for: id) {
                return (file, .loop)
            }
            if id.hasPrefix("topic."), let file = topicFiles.with({ $0[id] }) {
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
            if let sticker = Self.inlineSticker(for: id) {
                let textColor = id.hasPrefix(AuctionGiftFiles.prefix) ? theme.colors.text : theme.colors.accent
                return StickerInlineMedia(account: account, file: sticker.file, size: size, playPolicy: sticker.playPolicy, textColor: textColor)
            }
            if id.hasPrefix(ChatListLoomRows.avatarEmojiPrefix) {
                let rest = id.dropFirst(ChatListLoomRows.avatarEmojiPrefix.count).split(separator: ".")
                guard rest.count == 2, let decrease = Int(rest[0]), let raw = Int64(rest[1]), let peer = avatars?.peer(PeerId(raw)) else { return nil }
                return ChipAvatarMedia(account: account, peer: peer, side: max(1, size.width - 3 - CGFloat(decrease)))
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
            if name.hasPrefix(ChatListTopicBlock.prefix) {
                update(ChatListTopicBlock.image(named: name, color: theme.colors.grayText.withAlphaComponent(0.1)), false)
                return nil
            }
            if name.hasPrefix(ShiftedTopicInlineMedia.imagePrefix) {
                let original = "emoji:" + name.dropFirst(ShiftedTopicInlineMedia.imagePrefix.count)
                return fallback?.loadImage(original, size: size, scale: scale, update: update)
            }
            if name.hasPrefix(ChatListTimerBadge.imagePrefix) {
                let parts = name.dropFirst(ChatListTimerBadge.imagePrefix.count).split(separator: ":", maxSplits: 1)
                guard parts.count == 2, let peerId = Int64(parts[0]), size.width > 0, size.height > 0 else { return nil }
                let text = String(parts[1])
                let key = "\(size.width):\(size.height):\(scale):\(text)" as NSString
                let placeholder = timerPlaceholders.object(forKey: key) ?? ChatListTimerBadge.render(content: .color(.white), size: size, text: text, scale: scale)
                if let placeholder { timerPlaceholders.setObject(placeholder, forKey: key) }
                update(placeholder, false)
                return avatars?.loadImage(LoomPeerAvatars.name(PeerId(peerId)), size: CGSize(width: 50, height: 50), scale: scale) { avatar, _ in
                    guard let avatar, let image = ChatListTimerBadge.render(content: .image(avatar), size: size, text: text, scale: scale) else { return }
                    update(image, false)
                }
            }
            if name == Self.birthdayAvatarMaskName {
                update(Self.birthdayAvatarMasks[scale] ?? Self.birthdayAvatarMask(scale: scale), false)
                return nil
            }
            if rows.handles(name) { return rows.loadImage(name, size: size, scale: scale, update: update) }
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
            let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
            let signal = peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: scale, font: .avatar(side / 3 + 3), genCap: true, synchronousLoad: false) |> map { image, animated -> (CGImage?, Bool) in
                guard let image else { return (nil, animated) }
                return (RowImages.place(image, side: side, canvas: canvas, scale: scale), animated)
            } |> deliverOnMainQueue
            let disposable = signal.start(next: { image, animated in update(image, animated) })
            return LoomImageRequest { disposable.dispose() }
        }

        static func birthdayAvatarMask(scale: CGFloat) -> CGImage? {
            let size = CGSize(width: 30, height: 30)
            let cutout = CGRect(x: -26, y: -4, width: 38, height: 38)
            return generateImage(size, contextGenerator: { size, context in
                context.setFillColor(NSColor.white.cgColor)
                context.fill(CGRect(origin: .zero, size: size))
                context.setBlendMode(.copy)
                context.setFillColor(NSColor.clear.cgColor)
                context.fillEllipse(in: cutout)
            }, scale: scale)
        }

        static func place(_ image: CGImage, side: CGFloat, canvas: CGSize, scale: CGFloat) -> CGImage? {
            let width = Int(ceil(canvas.width * scale)), height = Int(ceil(canvas.height * scale))
            guard width > 0, height > 0, let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bitmapRowBytes(width: width), space: deviceColorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            ctx.scaleBy(x: scale, y: scale)
            ctx.draw(image, in: CGRect(x: 0, y: canvas.height - 3 - side, width: side, height: side))
            return ctx.makeImage()
        }
    }

    final class ChipAvatarMedia: LoomInlineMedia {
        private final class Holder: CALayer {
            let avatar = CALayer()
            var side: CGFloat = 0
            override func layoutSublayers() {
                super.layoutSublayers()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                avatar.frame = CGRect(x: 0, y: contentsAreFlipped() ? 3 : bounds.height - 3 - side, width: side, height: side)
                CATransaction.commit()
            }
        }
        private let holder = Holder()
        private let disposable: Disposable

        init(account: Account, peer: Peer, side: CGFloat) {
            holder.side = side
            holder.addSublayer(holder.avatar)
            holder.avatar.contentsGravity = .resize
            let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
            let avatar = holder.avatar
            disposable = (peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: System.backingScale, font: .avatar(side / 3 + 3), genCap: true, synchronousLoad: false) |> deliverOnMainQueue).start(next: { image, _ in
                avatar.contents = image
            })
            holder.setNeedsLayout()
        }

        deinit {
            disposable.dispose()
        }

        var layer: CALayer { holder }

        func setPlayable(_ playable: Bool) {}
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

    static func ringLayer(_ element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        guard name.hasPrefix(ringPrefix) else { return nil }
        let parts = name.dropFirst(ringPrefix.count).split(separator: ":")
        guard parts.count >= 3, let total = Int(parts[0]), let unseen = Int(parts[1]) else { return nil }
        let stats = EngineChatList.StoryStats(totalCount: total, unseenCount: unseen, hasUnseenCloseFriends: parts[2].hasPrefix("1"), hasLiveItems: parts[2].hasSuffix("l"))
        return StoryRingLayer(stats: stats, roundedRect: parts[2].contains("f"), loading: parts.count > 3)
    }

    private final class StoryRingLayer: LoomHostedLayer {
        private let ring = AvatarStoryIndicatorComponent.IndicatorLayer()
        private let stats: EngineChatList.StoryStats
        private let roundedRect: Bool
        private let loading: Bool

        init(stats: EngineChatList.StoryStats, roundedRect: Bool, loading: Bool) {
            self.stats = stats
            self.roundedRect = roundedRect
            self.loading = loading
        }

        var layer: CALayer { ring }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
            let component = AvatarStoryIndicatorComponent(stats: stats, presentation: theme, isRoundedRect: roundedRect)
            ring.update(component: component, availableSize: CGSize(width: size.width - 6, height: size.height - 6), transition: .immediate, displayProgress: loading)
        }
    }

    static func openStory(_ item: ChatListRowItem, key: String, view: LoomView?, loading: @escaping (Bool) -> Void) {
        let archive = item.peerId == nil
        guard let peerId = item.peerId ?? item.storyState?.items.first?.peer.id else { return }
        item.openStory(StoryInitialIndex(peerId: peerId, id: nil, messageId: nil, takeControl: { [weak view] _, _, _ in
            view?.interactionView(id: "avatar-" + key)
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
