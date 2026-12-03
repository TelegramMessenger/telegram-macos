import Cocoa
import FoundationUtils
import Postbox
import TelegramCore
import TelegramMediaUtils
import TelegramUtils
import TGUIKit

extension TelegramMediaFile {
    var isChatStaticSticker: Bool {
        if isStaticSticker {
            return true
        }
        guard isSticker, mimeType == "image/webp", !isAnimated, !isVideo, !isVoice, !isMusic, let size else {
            return false
        }
        return size >= 300 * 1024 && size <= 512 * 1024
    }
}

public class ChatLayoutUtils: NSObject {

    public static func contentSize(for media: Media, with width: CGFloat, hasText: Bool = false, webpIsFile: Bool = false, groupedLayout: GroupedLayout? = nil, spacing: CGFloat = 4.0) -> NSSize {
        let maxSize = NSSize(width: min(width, 320), height: min(width, 320))
        if let image = media as? TelegramMediaImage {
            return fittedImageSize(for: image.representationForDisplayAtSize(PixelDimensions(maxSize))?.dimensions.size, maxSize: maxSize, hasText: hasText)
        } else if let file = media as? TelegramMediaFile {
            return fileContentSize(for: file, width: width, maxSize: maxSize, hasText: hasText, webpIsFile: webpIsFile)
        } else if let map = media as? TelegramMediaMap {
            return map.venue != nil ? NSSize(width: width, height: 60) : NSSize(width: maxSize.width, height: 120)
        } else if let game = media as? TelegramMediaGame {
            if let file = game.file {
                return contentSize(for: file, with: width)
            }
        } else if media is TelegramMediaDice {
            return NSSize(width: 128, height: 128)
        } else if let paid = media as? TelegramMediaPaidContent {
            return paidContentSize(for: paid, width: width, maxSize: maxSize, hasText: hasText, groupedLayout: groupedLayout, spacing: spacing)
        }
        return NSSize(width: width, height: 40.0)
    }

    public static func contentNode(for media: Media, packs: Bool = false, webpIsFile: Bool = false) -> ChatMediaContentView.Type {
        if media is TelegramMediaImage {
            return ChatInteractiveContentView.self
        } else if let file = media as? TelegramMediaFile {
            return fileContentNode(for: file)
        } else if media is TelegramMediaMap {
            return ChatMapContentView.self
        } else if let dice = media as? TelegramMediaDice {
            return dice.emoji == slotsEmoji ? SlotsMediaContentView.self : ChatDiceContentView.self
        } else if let game = media as? TelegramMediaGame, let file = game.file {
            return contentNode(for: file)
        }
        return ChatMediaContentView.self
    }

    @inline(__always)
    private static func isGifMimeType(_ mimeType: String) -> Bool {
        let bytes = mimeType.utf8
        guard bytes.count >= 3 else {
            return false
        }
        let i2 = bytes.index(before: bytes.endIndex)
        let i1 = bytes.index(before: i2)
        let i0 = bytes.index(before: i1)
        return (bytes[i0] | 0x20) == 0x67 && (bytes[i1] | 0x20) == 0x69 && (bytes[i2] | 0x20) == 0x66
    }

    @inline(__always)
    private static func fittedImageSize(for dimensions: NSSize?, maxSize: NSSize, hasText: Bool) -> NSSize {
        var size = dimensions?.fitted(maxSize) ?? maxSize
        if size.width < 100 && size.height < 100 {
            size = size.aspectFitted(NSSize(width: 200, height: 200))
        }
        if hasText {
            size.width = max(maxSize.width, size.width)
        }
        size.width = max(size.width, 100)
        return NSSize(width: max(46, size.width), height: max(46, size.height))
    }

    @inline(__always)
    private static func animatedStickerSize(for file: TelegramMediaFile) -> NSSize {
        let side: CGFloat = (file.isEmojiAnimatedSticker || file.isCustomEmoji) ? 112 : 208
        let target = NSSize(width: side, height: side)
        if let dimensions = file.dimensions?.size, dimensions.width > 0, dimensions.height > 0 {
            return dimensions.aspectFitted(target)
        }
        return target
    }

    @inline(__always)
    private static func staticStickerSize(for file: TelegramMediaFile, contentSize: NSSize) -> NSSize {
        let side: CGFloat = file.fileName == "telegram-animoji.tgs" ? 112 : 208
        let target = NSSize(width: side, height: side)
        if contentSize == .zero {
            return target
        }
        let fitted = contentSize.aspectFitted(target)
        return NSSize(width: max(fitted.width, 40), height: max(fitted.height, 40))
    }

    @inline(__always)
    private static func videoContentSize(contentSize: NSSize, isVideo: Bool, width: CGFloat, maxSize: NSSize, hasText: Bool) -> NSSize {
        var resolved = contentSize
        if resolved.width == 0 || resolved.height == 0 {
            resolved = NSSize(width: 300, height: 300)
        }
        let aspectRatio = resolved.width / resolved.height
        let addition = max(300 - resolved.width, 300 - resolved.height)
        if addition > 0 {
            resolved.width += addition * aspectRatio
            resolved.height += addition
        }
        var size: NSSize
        if isVideo && resolved.width > resolved.height {
            size = resolved.aspectFitted(NSSize(width: min(420, width), height: resolved.height))
        } else {
            size = resolved.fitted(maxSize)
        }
        if hasText {
            size.width = max(maxSize.width, size.width)
        }
        return size
    }

    private static func fileContentSize(for file: TelegramMediaFile, width: CGFloat, maxSize: NSSize, hasText: Bool, webpIsFile: Bool) -> NSSize {
        var contentSize: NSSize = .zero
        var hasAudio = false
        var isVideo = false
        var isInstantVideo = false
        for attr in file.attributes {
            switch attr {
            case let .ImageSize(size):
                contentSize = size.size
            case let .Video(_, video, flags, _, _, _):
                if !isVideo {
                    isInstantVideo = flags.contains(.instantRoundVideo)
                }
                isVideo = true
                contentSize = video.size
                if contentSize.width < 50 && contentSize.height < 50 {
                    contentSize = maxSize
                }
            case .Audio:
                hasAudio = true
            default:
                break
            }
        }
        if hasAudio && !isVideo {
            return NSSize(width: width, height: 40)
        }
        if file.isWebm || file.isVideoSticker || (file.isAnimatedSticker && !webpIsFile) {
            return animatedStickerSize(for: file)
        }
        if file.isChatStaticSticker && !webpIsFile {
            return staticStickerSize(for: file, contentSize: contentSize)
        }
        if isInstantVideo {
            return NSSize(width: 280, height: 280)
        }
        if isVideo || (file.isAnimated && !isGifMimeType(file.mimeType)) {
            return videoContentSize(contentSize: contentSize, isVideo: isVideo, width: width, maxSize: maxSize, hasText: hasText)
        }
        if contentSize.height > 0 || !file.previewRepresentations.isEmpty {
            return NSSize(width: width, height: 70)
        }
        return NSSize(width: width, height: 40.0)
    }

    private static func paidContentSize(for paid: TelegramMediaPaidContent, width: CGFloat, maxSize: NSSize, hasText: Bool, groupedLayout: GroupedLayout?, spacing: CGFloat) -> NSSize {
        if paid.extendedMedia.count == 1 {
            switch paid.extendedMedia[0] {
            case let .preview(dimensions, _, _):
                return fittedImageSize(for: dimensions?.size, maxSize: maxSize, hasText: hasText)
            case let .full(media):
                return contentSize(for: media, with: width)
            }
        }
        if let groupedLayout {
            groupedLayout.measure(maxSize, spacing: spacing)
            return groupedLayout.dimensions
        }
        return NSSize(width: width, height: 40.0)
    }

    private static func fileContentNode(for file: TelegramMediaFile) -> ChatMediaContentView.Type {
        if file.probablySticker {
            return StickerMediaContentView.self
        } else if file.isInstantVideo {
            return ChatVideoMessageContentView.self
        } else if file.isVideo && !file.isAnimated {
            return ChatInteractiveContentView.self
        } else if file.isAnimated && !isGifMimeType(file.mimeType) {
            return ChatInteractiveContentView.self
        } else if file.isVoice {
            return ChatVoiceContentView.self
        } else if file.isMusic {
            return ChatMusicContentView.self
        } else {
            return ChatFileContentView.self
        }
    }
}
