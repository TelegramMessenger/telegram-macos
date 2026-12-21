import Postbox
import TelegramCore

public extension Media {


    var canHaveCaption: Bool {
        if supposeToBeSticker {
            return false
        }
        if self is TelegramMediaImage {
            return true
        } else if let file = self as? TelegramMediaFile {
            if file.isInstantVideo || file.isAnimatedSticker || file.isStaticSticker || file.isVoice {
                return false
            } else {
                return true
            }
        }
        return false
    }
}

public extension Media {
    var isGraphicFile:Bool {
        if let media = self as? TelegramMediaFile {
            return media.mimeType.hasPrefix("image") && (media.mimeType.contains("png") || media.mimeType.contains("jpg") || media.mimeType.contains("jpeg") || media.mimeType.contains("tiff") || media.mimeType.contains("heic"))
        }
        return false
    }

    var probablySticker: Bool {
        guard let file = self as? TelegramMediaFile else {
            return false
        }
        if file.isAnimatedSticker {
            return true
        }
        if file.isStaticSticker {
            return true
        }
        if file.isVideoSticker {
            return true
        }
        if file.mimeType == "image/webp" {
            return true
        }
        return false
    }

    var isVideoFile:Bool {
        if let media = self as? TelegramMediaFile {
            return media.mimeType.hasPrefix("video/mp4") || media.mimeType.hasPrefix("video/mov") || media.mimeType.hasPrefix("video/avi")
        }
        return false
    }
    var hasNoSound: Bool {
        if let media = self as? TelegramMediaFile {
            for attr in media.attributes {
                switch attr {
                case let .Video(_, _, flags, _, _, _, _):
                    return flags.contains(.isSilent)
                default:
                    return false
                }
            }
        }
        return false
    }

    var supposeToBeSticker:Bool {
        if let media = self as? TelegramMediaFile {
            if media.mimeType.hasPrefix("image/webp") {
                return true
            }
        }
        return false
    }
}
