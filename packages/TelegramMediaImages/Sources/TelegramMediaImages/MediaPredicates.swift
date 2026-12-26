import Foundation
import TelegramCore
import Postbox

public extension Media {
    var isInteractiveMedia: Bool {
        if self is TelegramMediaImage {
            return true
        } else if let file = self as? TelegramMediaFile {
            return (file.isVideo && !file.isWebm) || (file.isAnimated && !file.mimeType.lowercased().hasSuffix("gif") && !file.isWebm)
        } else if let map = self as? TelegramMediaMap {
            return map.venue == nil
        } else if self is TelegramMediaDice {
            return false
        } else if self is TelegramMediaPaidContent {
            return true
        }
        return false
    }
}

public extension [Media] {
    var albums: [Range<Int>] {
        indices.reduce(into: []) { albums, item in
            guard let album = albums.last, album.count < 10, self[item].isInteractiveMedia == self[item - 1].isInteractiveMedia else { return albums.append(item ..< item + 1) }
            albums[albums.count - 1] = album.lowerBound ..< item + 1
        }
    }
}

public extension TelegramMediaFile {
    @inline(__always)
    var hasGifMimeType: Bool {
        let bytes = mimeType.utf8
        guard bytes.count >= 3 else {
            return false
        }
        let i2 = bytes.index(before: bytes.endIndex)
        let i1 = bytes.index(before: i2)
        let i0 = bytes.index(before: i1)
        return (bytes[i0] | 0x20) == 0x67 && (bytes[i1] | 0x20) == 0x69 && (bytes[i2] | 0x20) == 0x66
    }
}
