import ChatCore
import Foundation
import Postbox
import TelegramCore
import TelegramMedia
import TelegramUtils

extension TelegramMediaFile {
    public var isChatStaticSticker: Bool {
        guard mimeType == "image/webp", isSticker, !isAnimated, !isVideo, !isVoice, !isMusic else {
            return isStaticSticker
        }
        return elapsedSize <= 512 * 1024
    }
}

public class ChatLayoutUtils: NSObject {

    public static func contentSize(for media: Media, with width: CGFloat, hasText: Bool = false, webpIsFile: Bool = false, groupedLayout: GroupedLayout? = nil, spacing: CGFloat = 4.0, bubble: Bool = false, captionWidth: CGFloat? = nil) -> NSSize {
        let metrics = ChatHistoryMetrics.current
        let side = min(width, metrics.mediaMaxSize)
        let limit = CGSize(width: side, height: side)
        func dimensions(_ kind: String, _ size: CGSize? = nil, video: Bool = false, animated: Bool = false, emoji: Bool = false, preview: Bool = false) -> CGSize {
            let plan = ChatHistoryStatus.plan("mediaDimensions", [
                "kind": .string(kind), "width": .double(width), "size": ChatHistoryStatus.size(size), "m": metrics.mediaLayout,
                "bubble": .bool(bubble), "caption": .bool(hasText), "video": .bool(video), "animated": .bool(animated),
                "emoji": .bool(emoji), "preview": .bool(preview), "captionWidth": captionWidth.map { .double($0) } ?? .null
            ])
            return CGSize(width: plan?["width"]?.asFiniteDouble ?? 0, height: plan?["height"]?.asFiniteDouble ?? 0)
        }
        if let image = media as? TelegramMediaImage {
            return dimensions("photo", image.representationForDisplayAtSize(PixelDimensions(limit))?.dimensions.size)
        }
        if let file = media as? TelegramMediaFile {
            var size = CGSize.zero
            var audio = false
            var video = false
            var round = false
            for attr in file.attributes {
                switch attr {
                case let .ImageSize(value): size = value.size
                case let .Video(_, value, flags, _, _, _, _):
                    if !video { round = flags.contains(.instantRoundVideo) }
                    video = true
                    size = value.size
                case .Audio: audio = true
                default: break
                }
            }
            if audio && !video { return dimensions("audio") }
            if file.isWebm || file.isVideoSticker || (file.isAnimatedSticker && !webpIsFile) {
                return dimensions("sticker", file.dimensions?.size, animated: true, emoji: file.isEmojiAnimatedSticker || file.isCustomEmoji)
            }
            if file.isChatStaticSticker && !webpIsFile {
                return dimensions("sticker", size, emoji: file.fileName == "telegram-animoji.tgs")
            }
            if round { return dimensions("round") }
            if video || (file.isAnimated && !isGifMimeType(file.mimeType)) {
                return dimensions("video", size, video: video)
            }
            return dimensions("file", preview: size.height > 0 || !file.previewRepresentations.isEmpty)
        }
        if let map = media as? TelegramMediaMap { return dimensions(map.venue == nil ? "map" : "venue") }
        if let game = media as? TelegramMediaGame, let file = game.file { return contentSize(for: file, with: width) }
        if media is TelegramMediaDice { return dimensions("dice") }
        if let paid = media as? TelegramMediaPaidContent {
            if paid.extendedMedia.count == 1 {
                switch paid.extendedMedia[0] {
                case let .preview(size, _, _): return dimensions("photo", size?.size)
                case let .full(media): return contentSize(for: media, with: width, bubble: bubble)
                }
            }
            if let groupedLayout {
                groupedLayout.measure(limit, spacing: spacing)
                return groupedLayout.dimensions
            }
        }
        return dimensions("file")
    }

    public static func contentKind(for media: Media) -> ChatMediaContentKind {
        if media is TelegramMediaImage {
            return .interactive
        } else if let file = media as? TelegramMediaFile {
            return fileContentKind(for: file)
        } else if media is TelegramMediaMap {
            return .map
        } else if let game = media as? TelegramMediaGame, let file = game.file {
            return contentKind(for: file)
        }
        return .unsupported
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

    private static func fileContentKind(for file: TelegramMediaFile) -> ChatMediaContentKind {
        if file.probablySticker {
            return .sticker
        } else if file.isInstantVideo {
            return .instantVideo
        } else if file.isVideo && !file.isAnimated {
            return .interactive
        } else if file.isAnimated && !isGifMimeType(file.mimeType) {
            return .interactive
        } else if file.isVoice {
            return .voice
        } else if file.isMusic {
            return .music
        } else {
            return .file
        }
    }
}

public enum ChatMediaContentKind: Equatable {
    case interactive
    case instantVideo
    case voice
    case music
    case file
    case sticker
    case map
    case unsupported
}
