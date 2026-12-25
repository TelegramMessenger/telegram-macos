import Foundation; import Colors
import PlatformServices
import Strings

import Postbox
import TelegramCore


public final class VideoMediaResourceAdjustments: PostboxCoding, ValueEquatable {
    let data: MemoryBuffer
    let digest: MemoryBuffer
    
    public init(decoder: PostboxDecoder) {
        self.data = decoder.decodeBytesForKey("d")!
        self.digest = decoder.decodeBytesForKey("h")!
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeBytes(self.data, forKey: "d")
        encoder.encodeBytes(self.digest, forKey: "h")
    }
    
    public func isValueEqual(to rhs: VideoMediaResourceAdjustments) -> Bool {
        let lhs = self
        return lhs.data == rhs.data && lhs.digest == rhs.digest
    }
}

struct VideoLibraryMediaResourceId {
    let localIdentifier: String
    let adjustmentsDigest: MemoryBuffer?
    
    var uniqueId: String {
        if let adjustmentsDigest = self.adjustmentsDigest {
            return "vi-\(self.localIdentifier.replacingOccurrences(of: "/", with: "_"))-\(adjustmentsDigest.description)"
        } else {
            return "vi-\(self.localIdentifier.replacingOccurrences(of: "/", with: "_"))"
        }
    }
}

final class VideoLibraryMediaResource: TelegramMediaResource {
    func isEqual(to: MediaResource) -> Bool {
        return to.id == self.id
    }
    
    let localIdentifier: String
    let adjustments: VideoMediaResourceAdjustments?
    
    var headerSize: Int32 {
        return 32 * 1024
    }
    
    var size: Int64? {
        return nil
    }
    
    required init(decoder: PostboxDecoder) {
        self.localIdentifier = decoder.decodeStringForKey("i", orElse: "")
        self.adjustments = decoder.decodeObjectForKey("a", decoder: { VideoMediaResourceAdjustments(decoder: $0) }) as? VideoMediaResourceAdjustments
    }
    
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.localIdentifier, forKey: "i")
        if let adjustments = self.adjustments {
            encoder.encodeObject(adjustments, forKey: "a")
        } else {
            encoder.encodeNil(forKey: "a")
        }
    }
    
    var id: MediaResourceId {
        return .init(VideoLibraryMediaResourceId(localIdentifier: self.localIdentifier, adjustmentsDigest: self.adjustments?.digest).uniqueId)
    }

}

struct LocalFileGifMediaResourceId {
    let randomId: Int64
    
    var uniqueId: String {
        return "lgif-\(self.randomId)"
    }
}



public final class LocalFileGifMediaResource: TelegramMediaResource {
    public func isEqual(to: MediaResource) -> Bool {
        return to.id == self.id
    }
    
    public var size: Int64? {
        return nil
    }
    
    public let randomId: Int64
    public let path: String
    
    public init(randomId: Int64, path: String) {
        self.randomId = randomId
        self.path = path
    }
    
    public required init(decoder: PostboxDecoder) {
        self.randomId = decoder.decodeInt64ForKey("i", orElse: 0)
        self.path = decoder.decodeStringForKey("p", orElse: "")
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.randomId, forKey: "i")
        encoder.encodeString(self.path, forKey: "p")
    }
    
    public var id: MediaResourceId {
        return .init(LocalFileGifMediaResourceId(randomId: self.randomId).uniqueId)
    }
    
}

struct LocalFileVideoMediaResourceId {
    let randomId: Int64
    
    var uniqueId: String {
        return "lmov-\(self.randomId)"
    }
}

public final class LocalFileVideoMediaResource: TelegramMediaResource {
    
    public func isEqual(to: MediaResource) -> Bool {
        if let to = to as? LocalFileVideoMediaResource {
            return self.randomId == to.randomId && self.path == to.path
        } else {
            return false
        }
    }
    public var headerSize: Int32 {
        return streamingVideoHeaderSize(path: path)
    }

    public var size: Int64? {
        return nil
    }

    public let randomId: Int64
    public let path: String
    
    public init(randomId: Int64, path: String) {
        self.randomId = randomId
        self.path = path
    }
    
    public required init(decoder: PostboxDecoder) {
        self.randomId = decoder.decodeInt64ForKey("i", orElse: 0)
        self.path = decoder.decodeStringForKey("p", orElse: "")
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.randomId, forKey: "i")
        encoder.encodeString(self.path, forKey: "p")
    }
    
    public var id: MediaResourceId {
        return .init(LocalFileVideoMediaResourceId(randomId: self.randomId).uniqueId)
    }
    
}

struct LottieSoundMediaResourceId {
    let randomId: Int64
    
    var uniqueId: String {
        return "lottie-sound-\(self.randomId)"
    }
}

public final class LottieSoundMediaResource: TelegramMediaResource {
    public func isEqual(to: MediaResource) -> Bool {
        return to.id == self.id
    }
    public let randomId: Int64
    public let data: Data
    
    public var size: Int64? {
        return nil
    }
    
    public required init(decoder: PostboxDecoder) {
        self.randomId = decoder.decodeInt64ForKey("i", orElse: 0)
        self.data = decoder.decodeDataForKey("d") ?? Data()
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.randomId, forKey: "i")
        encoder.encodeData(self.data, forKey: "d")
    }
    
    public var id: MediaResourceId {
        return .init(LottieSoundMediaResourceId(randomId: self.randomId).uniqueId)
    }
    
}



struct LocalFileArchiveMediaResourceId {
    let randomId: Int64
    
    var uniqueId: String {
        return "larchive-\(self.randomId)"
    }
}

public final class LocalFileArchiveMediaResource: TelegramMediaResource {
    public func isEqual(to: MediaResource) -> Bool {
        return to.id == self.id
    }
    public let randomId: Int64
    public let path: String
    
    public var headerSize: Int32 {
        return 32 * 1024
    }
    
    public var size: Int64? {
        return nil
    }
    
    public init(randomId: Int64, path: String) {
        self.randomId = randomId
        self.path = path
    }
    
    public required init(decoder: PostboxDecoder) {
        self.randomId = decoder.decodeInt64ForKey("i", orElse: 0)
        self.path = decoder.decodeStringForKey("p", orElse: "")
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.randomId, forKey: "i")
        encoder.encodeString(self.path, forKey: "p")
    }
    
    public var id: MediaResourceId {
        return .init(LocalFileArchiveMediaResourceId(randomId: self.randomId).uniqueId)
    }

}


struct ExternalMusicAlbumArtResourceId {
    let title: String
    let performer: String
    let isThumbnail: Bool
    
    var uniqueId: String {
        let id = "ext-album-art-\(isThumbnail ? "thump" : "full")-\(self.title.replacingOccurrences(of: "/", with: "_"))-\(self.performer.replacingOccurrences(of: "/", with: "_"))"
        #if os(Windows)
        return PlatformDownloadName.windowsComponent(id) ?? id
        #else
        return id
        #endif
    }
}


public class ExternalMusicAlbumArtResource: TelegramMediaResource {
    public func isEqual(to: MediaResource) -> Bool {
        return to.id == self.id
    }
    public let title: String
    public let performer: String
    public let isThumbnail: Bool
    
    public init(title: String, performer: String, isThumbnail: Bool) {
        self.title = title
        self.performer = performer
        self.isThumbnail = isThumbnail
    }
    
    public var size: Int64? {
        return nil
    }
    
    public required init(decoder: PostboxDecoder) {
        self.title = decoder.decodeStringForKey("t", orElse: "")
        self.performer = decoder.decodeStringForKey("p", orElse: "")
        self.isThumbnail = decoder.decodeInt32ForKey("th", orElse: 1) != 0
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.title, forKey: "t")
        encoder.encodeString(self.performer, forKey: "p")
        encoder.encodeInt32(self.isThumbnail ? 1 : 0, forKey: "th")
    }
    
    public var id: MediaResourceId {
        return .init(ExternalMusicAlbumArtResourceId(title: self.title, performer: self.performer, isThumbnail: self.isThumbnail).uniqueId)
    }

}


struct LocalBundleResourceId {
    let name: String
    let ext: String
    let colorHex: String?
    let resize: Bool

    init(name: String, ext: String, colorHex: String? = nil, resize: Bool = true) {
        self.name = name
        self.ext = ext
        self.colorHex = colorHex
        self.resize = resize
    }

    var uniqueId: String {
        if let colorHex = self.colorHex {
            return "local-bundle-\(self.name)-\(self.ext)-\(colorHex)-\(self.resize ? 1 : 0)"
        }
        if !self.resize {
            return "local-bundle-\(self.name)-\(self.ext)-nr"
        }
        return "local-bundle-\(self.name)-\(self.ext)"
    }
}

public class LocalBundleResource: TelegramMediaResource {
    
    
    public let name: String
    public let ext: String
    public let color: PlatformColor?
    public let resize: Bool
    public init(name: String, ext: String, color: PlatformColor? = nil, resize: Bool = true) {
        self.name = name
        self.ext = ext
        self.color = color
        self.resize = resize
    }
    
    public var size: Int64? {
        return nil
    }
    
    public required init(decoder: PostboxDecoder) {
        self.name = decoder.decodeStringForKey("n", orElse: "")
        self.ext = decoder.decodeStringForKey("e", orElse: "")
        if let hexColor = decoder.decodeOptionalStringForKey("c") {
            self.color = PlatformColor(hexString: hexColor)
        } else {
            self.color = nil
        }
        self.resize = decoder.decodeBoolForKey("nr", orElse: true)
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.name, forKey: "n")
        encoder.encodeString(self.ext, forKey: "e")
        if let color = self.color {
            encoder.encodeString(color.hexString, forKey: "c")
        } else {
            encoder.encodeNil(forKey: "c")
        }
        encoder.encodeBool(self.resize, forKey: "nr")
    }
    
    public var id: MediaResourceId {
        return .init(LocalBundleResourceId(name: self.name, ext: self.ext, colorHex: self.color?.hexString, resize: self.resize).uniqueId)
    }
    
    public func isEqual(to: MediaResource) -> Bool {
        return to.id == self.id
    }

    public var path: String? {
        return LocalBundleResources.path(name: name, ext: ext)
    }
}


struct ForumTopicIconResourceId {
    let title: String
    let bgColors: [PlatformColor]
    let strokeColors: [PlatformColor]
    var uniqueId: String {
        return "forum-topic-icon-\(self.title)-\(self.bgColors.map { $0.hexString })-\(self.strokeColors.map { $0.hexString })"
    }
}
public class ForumTopicIconResource: TelegramMediaResource {
    
    
    public let title: String
    public let iconColor: Int32
    public let bgColors: [PlatformColor]
    public let strokeColors: [PlatformColor]

    public init(title: String, bgColors: [PlatformColor], strokeColors: [PlatformColor], iconColor: Int32) {
        self.title = title
        self.bgColors = bgColors
        self.strokeColors = strokeColors
        self.iconColor = iconColor
    }
    
    public var size: Int64? {
        return nil
    }
    
    public required init(decoder: PostboxDecoder) {
        self.title = decoder.decodeStringForKey("t", orElse: "")
        self.iconColor = decoder.decodeInt32ForKey("i", orElse: 0)
        self.bgColors = decoder.decodeStringArrayForKey("b").compactMap {
            .init(hexString: $0)
        }
        self.strokeColors = decoder.decodeStringArrayForKey("s").compactMap {
            .init(hexString: $0)
        }
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.title, forKey: "t")
        encoder.encodeInt32(self.iconColor, forKey: "i")
        encoder.encodeStringArray(self.bgColors.map { $0.hexString }, forKey: "b")
        encoder.encodeStringArray(self.strokeColors.map { $0.hexString }, forKey: "s")
    }
    
    public var id: MediaResourceId {
        return .init(ForumTopicIconResourceId(title: title, bgColors: bgColors, strokeColors: self.strokeColors).uniqueId)
    }
    
    public func isEqual(to: MediaResource) -> Bool {
        return to.id == self.id
    }

}
