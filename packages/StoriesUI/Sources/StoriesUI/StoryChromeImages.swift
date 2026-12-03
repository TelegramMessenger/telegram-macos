import AppKit
import LoomUI
import ShortPeerRow
import TelegramCore
import TelegramTheme
import TGUIKit

final class StoryChromeImages: LoomImageSource {
    static let prefix = "storyChrome:"
    static let more = prefix + "more"
    static let muted = prefix + "muted"
    static let unmuted = prefix + "unmuted"
    static let cantUnmute = prefix + "cantUnmute"
    static let privacyCloseFriends = prefix + "privacy.closeFriends"
    static let privacySelectedContacts = prefix + "privacy.selectedContacts"
    static let privacyContacts = prefix + "privacy.contacts"
    static let repost = prefix + "repost"
    static let live = prefix + "live"
    static let music = prefix + "music"
    static let areaCoverLight = prefix + "areaCover.light"
    static let areaCoverDark = prefix + "areaCover.dark"
    static let areaShadow = prefix + "areaShadow"
    static let counterPrefix = prefix + "counter."
    static let captionMedia = prefix + "caption"
    static let repostIconLayer = prefix + "layer.repost.icon"
    static let repostDashLayer = prefix + "layer.repost.dash"

    let avatars: LoomPeerAvatars
    private let pipeline = LoomImagePipeline()

    init(account: Account) {
        avatars = LoomPeerAvatars(account: account, fallback: nil, placeholderFont: { size in
            size.width > 20 ? NSFont.avatar(13) : NSFont.avatar(4)
        })
        install(StoryChromeImages.more) { TelegramThemeHooks.shared.image(.iconStoryMore).precomposed(NSColor.white) }
        install(StoryChromeImages.muted) { TelegramThemeHooks.shared.image(.iconStoryMute).precomposed(NSColor.white) }
        install(StoryChromeImages.unmuted) { TelegramThemeHooks.shared.image(.iconStoryUnmute).precomposed(NSColor.white) }
        install(StoryChromeImages.cantUnmute) { TelegramThemeHooks.shared.image(.iconStoryMute).precomposed(NSColor.white.withAlphaComponent(0.75)) }
        install(StoryChromeImages.privacyCloseFriends) { TelegramThemeHooks.shared.image(.iconStoryCloseFriends).precomposed() }
        install(StoryChromeImages.privacySelectedContacts) { TelegramThemeHooks.shared.image(.iconStorySelectedContacts).precomposed() }
        install(StoryChromeImages.privacyContacts) { TelegramThemeHooks.shared.image(.iconStoryContacts).precomposed() }
        install(StoryChromeImages.repost) { TelegramThemeHooks.shared.image(.iconStoryViewRepost).precomposed(NSColor.white) }
        install(StoryChromeImages.live) { StoriesHooks.shared.generateLiveStreamBadge(9.5, nil) }
        install(StoryChromeImages.music) { TelegramThemeHooks.shared.image(.iconPeerMusicWaveform).precomposed(NSColor.white) }
        install(StoryChromeImages.areaCoverLight) { StoryChromeImages.tinted(TelegramThemeHooks.shared.image(.iconStoryInlineReaction), color: NSColor.white) }
        install(StoryChromeImages.areaCoverDark) { StoryChromeImages.tinted(TelegramThemeHooks.shared.image(.iconStoryInlineReaction), color: NSColor(rgb: 0x000000, alpha: 0.5)) }
        install(StoryChromeImages.areaShadow) { TelegramThemeHooks.shared.image(.iconStoryInlineReactionShadow).precomposed() }
    }

    private static func tinted(_ image: NSImage, color: NSColor) -> CGImage {
        let scale = System.backingScale
        let result = NSImage(size: image.size, flipped: false) { rect in
            color.set()
            rect.insetBy(dx: 2, dy: 2).fill()
            image.draw(in: rect, from: NSRect(origin: .zero, size: image.size), operation: .destinationIn, fraction: 1.0)
            return true
        }
        var proposed = NSRect(origin: .zero, size: NSSize(width: image.size.width * scale, height: image.size.height * scale))
        return result.cgImage(forProposedRect: &proposed, context: nil, hints: nil) ?? image.precomposed(color)
    }

    private func install(_ name: String, _ make: @escaping () -> CGImage) {
        pipeline.register(name) { _, _, _, deliver in
            deliver(make(), true)
            return nil
        }
    }

    static let repostSize: CGSize = TelegramThemeHooks.shared.image(.iconStoryViewRepost).precomposed(NSColor.white).backingSize

    static let musicSize: CGSize = TelegramThemeHooks.shared.image(.iconPeerMusicWaveform).precomposed(NSColor.white).backingSize

    static let liveSize: CGSize = StoriesHooks.shared.generateLiveStreamBadge(9.5, nil).backingSize

    func handles(_ name: String) -> Bool {
        name.hasPrefix(StoryChromeImages.prefix) || avatars.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(StoryChromeImages.prefix) ? pipeline.appliesTransforms(name) : avatars.appliesTransforms(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        name.hasPrefix(StoryChromeImages.prefix)
            ? pipeline.loadImage(name, size: size, scale: scale, update: update)
            : avatars.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        name.hasPrefix(StoryChromeImages.prefix)
            ? pipeline.loadImage(name, size: size, scale: scale, options: options, update: update)
            : avatars.loadImage(name, size: size, scale: scale, options: options, update: update)
    }
}
