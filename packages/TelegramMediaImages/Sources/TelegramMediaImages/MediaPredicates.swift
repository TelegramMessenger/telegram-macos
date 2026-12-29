import Foundation
import TelegramCore

public extension EngineRawMedia {
    var isInteractiveMedia: Bool {
        switch self {
        case is TelegramMediaImage, is TelegramMediaPaidContent: return true
        case let file as TelegramMediaFile: return !file.isWebm && (file.isVideo || file.isAnimated && !file.hasGifMimeType)
        case let map as TelegramMediaMap: return map.venue == nil
        default: return false
        }
    }
}

public extension [EngineRawMedia] {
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
