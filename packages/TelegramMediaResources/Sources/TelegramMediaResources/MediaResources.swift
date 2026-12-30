import Foundation; import Colors
import PlatformServices
import SwiftSignalKit
import TelegramCore

public protocol UnsizedMediaResource: TelegramMediaResource {}

public extension UnsizedMediaResource {
    var size: Int64? { nil }
    func isEqual(to: EngineRawMediaResource) -> Bool { to.id == id }
}

public final class VideoMediaResourceAdjustments: EnginePostboxCoding {
    let data: EngineMemoryBuffer, digest: EngineMemoryBuffer
    
    public init(decoder: EnginePostboxDecoder) {
        self.data = decoder.decodeBytesForKey("d")!
        self.digest = decoder.decodeBytesForKey("h")!
    }
    
    public func encode(_ encoder: EnginePostboxEncoder) {
        encoder.encodeBytes(self.data, forKey: "d")
        encoder.encodeBytes(self.digest, forKey: "h")
    }
}

final class VideoLibraryMediaResource: UnsizedMediaResource {
    let localIdentifier: String
    let adjustments: VideoMediaResourceAdjustments?
    
    var headerSize: Int32 { 32 * 1024 }
    
    required init(decoder: EnginePostboxDecoder) {
        self.localIdentifier = decoder.decodeStringForKey("i", orElse: "")
        self.adjustments = decoder.decodeObjectForKey("a", decoder: { VideoMediaResourceAdjustments(decoder: $0) }) as? VideoMediaResourceAdjustments
    }
    
    func encode(_ encoder: EnginePostboxEncoder) {
        encoder.encodeString(self.localIdentifier, forKey: "i")
        if let adjustments = self.adjustments {
            encoder.encodeObject(adjustments, forKey: "a")
        } else {
            encoder.encodeNil(forKey: "a")
        }
    }
    
    var id: EngineRawMediaResourceId {
        let base = "vi-\(localIdentifier.replacingOccurrences(of: "/", with: "_"))"
        if let digest = adjustments?.digest { return .init("\(base)-\(digest.description)") }
        return .init(base)
    }
}

public class LocalPathMediaResource: UnsizedMediaResource {
    public let randomId: Int64, path: String

    class var prefix: String { "local" }

    public var id: EngineRawMediaResourceId { .init("\(type(of: self).prefix)-\(randomId)") }
    public var headerSize: Int32 { 0 }

    public init(randomId: Int64, path: String) {
        (self.randomId, self.path) = (randomId, path)
    }

    public required init(decoder: EnginePostboxDecoder) {
        randomId = decoder.decodeInt64ForKey("i", orElse: 0)
        path = decoder.decodeStringForKey("p", orElse: "")
    }

    public func encode(_ encoder: EnginePostboxEncoder) {
        encoder.encodeInt64(randomId, forKey: "i")
        encoder.encodeString(path, forKey: "p")
    }

    public func isEqual(to: EngineRawMediaResource) -> Bool { to.id == id }
}

public final class LocalFileGifMediaResource: LocalPathMediaResource {
    override class var prefix: String { "lgif" }
}

public final class LocalFileArchiveMediaResource: LocalPathMediaResource {
    override class var prefix: String { "larchive" }
    public override var headerSize: Int32 { 32 * 1024 }
    private let stagingStamp: Atomic<String?>?
    public var isStagingDirectory: Bool { stagingStamp != nil }
    public var stagingVersion: String? { stagingStamp?.with { $0 } }
    public override func isEqual(to other: EngineRawMediaResource) -> Bool {
        guard let other = other as? LocalFileArchiveMediaResource else { return false }
        return randomId == other.randomId && path == other.path && stagingVersion == other.stagingVersion
    }
    public func isStored(in engine: TelegramEngine) -> Bool {
        engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(id)) != nil
    }
    @discardableResult public func finishStorage(in engine: TelegramEngine) -> Bool {
        guard isStored(in: engine) else { return false }
        if isStagingDirectory, !PlatformFiles.hasQueuedArchive(URL(fileURLWithPath: path)), matchesStagingDirectory(consume: true) { try? FileManager.default.removeItem(atPath: path) }
        return true
    }
    public init(randomId: Int64, path: String, isStagingDirectory: Bool = false) {
        stagingStamp = isStagingDirectory ? Atomic(value: nil) : nil
        super.init(randomId: randomId, path: path)
    }

    public required init(decoder: EnginePostboxDecoder) {
        stagingStamp = decoder.decodeOptionalStringForKey("s").map { Atomic(value: $0) }
        super.init(decoder: decoder)
    }

    public override func encode(_ encoder: EnginePostboxEncoder) {
        super.encode(encoder)
        if let stagingStamp { encoder.encodeString(stagingStamp.with { $0 } ?? "", forKey: "s") }
    }

    public func matchesStagingDirectory(bind: Bool = false, consume: Bool = false) -> Bool {
        let previous = consume ? stagingStamp?.swap("") : nil
        guard let stagingStamp, PlatformFiles.kind(URL(fileURLWithPath: path)) == .directory,
              let stamp = Platform.current.regularFiles.version(ofFile: path)?.stamp else { return false }
        return consume ? previous == stamp : stagingStamp.modify { $0 ?? (bind ? stamp : nil) } == stamp
    }
}

public final class LocalFileVideoMediaResource: LocalPathMediaResource {
    override class var prefix: String { "lmov" }
    public override var headerSize: Int32 { streamingVideoHeaderSize(path: path) }
    public let isUniquelyReferencedTemporaryFile: Bool

    public init(randomId: Int64, path: String, isUniquelyReferencedTemporaryFile: Bool = false) {
        self.isUniquelyReferencedTemporaryFile = isUniquelyReferencedTemporaryFile
        super.init(randomId: randomId, path: path)
    }

    public required init(decoder: EnginePostboxDecoder) {
        isUniquelyReferencedTemporaryFile = decoder.decodeBoolForKey("t", orElse: false)
        super.init(decoder: decoder)
    }

    public override func encode(_ encoder: EnginePostboxEncoder) {
        super.encode(encoder)
        encoder.encodeBool(isUniquelyReferencedTemporaryFile, forKey: "t")
    }

    public func removeFile(isStored: (LocalFileVideoMediaResource) -> Bool) {
        guard isUniquelyReferencedTemporaryFile, isStored(self) else { return }
        Queue.concurrentDefaultQueue().async { PlatformFiles.remove(URL(fileURLWithPath: self.path)) }
    }

    public override func isEqual(to: EngineRawMediaResource) -> Bool {
        (to as? LocalFileVideoMediaResource).map { randomId == $0.randomId && path == $0.path } ?? false
    }
}

public final class LottieSoundMediaResource: UnsizedMediaResource {
    public let randomId: Int64
    public let data: Data
    
    public required init(decoder: EnginePostboxDecoder) {
        self.randomId = decoder.decodeInt64ForKey("i", orElse: 0)
        self.data = decoder.decodeDataForKey("d") ?? Data()
    }
    
    public func encode(_ encoder: EnginePostboxEncoder) {
        encoder.encodeInt64(self.randomId, forKey: "i")
        encoder.encodeData(self.data, forKey: "d")
    }
    
    public var id: EngineRawMediaResourceId { .init("lottie-sound-\(randomId)") }
}

public class ExternalMusicAlbumArtResource: UnsizedMediaResource {
    public let title: String, performer: String
    public let isThumbnail: Bool
    
    public init(title: String, performer: String, isThumbnail: Bool) {
        (self.title, self.performer, self.isThumbnail) = (title, performer, isThumbnail)
    }
    
    public required init(decoder: EnginePostboxDecoder) {
        self.title = decoder.decodeStringForKey("t", orElse: "")
        self.performer = decoder.decodeStringForKey("p", orElse: "")
        self.isThumbnail = decoder.decodeInt32ForKey("th", orElse: 1) != 0
    }
    
    public func encode(_ encoder: EnginePostboxEncoder) {
        encoder.encodeString(self.title, forKey: "t")
        encoder.encodeString(self.performer, forKey: "p")
        encoder.encodeInt32(self.isThumbnail ? 1 : 0, forKey: "th")
    }
    
    public var id: EngineRawMediaResourceId {
        let id = "ext-album-art-\(isThumbnail ? "thump" : "full")-\(title.replacingOccurrences(of: "/", with: "_"))-\(performer.replacingOccurrences(of: "/", with: "_"))"
        #if os(Windows)
        return .init(PlatformDownloadName.windowsComponent(id) ?? id)
        #else
        return .init(id)
        #endif
    }
}

public class LocalBundleResource: UnsizedMediaResource {
    public let name: String, ext: String
    public let color: PlatformColor?
    public let resize: Bool
    public init(name: String, ext: String, color: PlatformColor? = nil, resize: Bool = true) {
        (self.name, self.ext, self.color, self.resize) = (name, ext, color, resize)
    }
    
    public required init(decoder: EnginePostboxDecoder) {
        self.name = decoder.decodeStringForKey("n", orElse: "")
        self.ext = decoder.decodeStringForKey("e", orElse: "")
        self.color = decoder.decodeOptionalStringForKey("c").flatMap { PlatformColor(hexString: $0) }
        self.resize = decoder.decodeBoolForKey("nr", orElse: true)
    }
    
    public func encode(_ encoder: EnginePostboxEncoder) {
        encoder.encodeString(self.name, forKey: "n")
        encoder.encodeString(self.ext, forKey: "e")
        if let color = self.color {
            encoder.encodeString(color.hexString, forKey: "c")
        } else {
            encoder.encodeNil(forKey: "c")
        }
        encoder.encodeBool(self.resize, forKey: "nr")
    }
    
    public var id: EngineRawMediaResourceId {
        let base = "local-bundle-\(name)-\(ext)"
        if let color { return .init("\(base)-\(color.hexString)-\(resize ? 1 : 0)") }
        return .init(resize ? base : "\(base)-nr")
    }

    public var path: String? { LocalBundleResources.path(name: name, ext: ext) }
}

public class ForumTopicIconResource: UnsizedMediaResource {
    public let title: String
    public let iconColor: Int32
    public let bgColors: [PlatformColor]
    public let strokeColors: [PlatformColor]

    public init(title: String, bgColors: [PlatformColor], strokeColors: [PlatformColor], iconColor: Int32) {
        (self.title, self.bgColors, self.strokeColors, self.iconColor) = (title, bgColors, strokeColors, iconColor)
    }
    
    public required init(decoder: EnginePostboxDecoder) {
        self.title = decoder.decodeStringForKey("t", orElse: "")
        self.iconColor = decoder.decodeInt32ForKey("i", orElse: 0)
        self.bgColors = decoder.decodeStringArrayForKey("b").compactMap {
            .init(hexString: $0)
        }
        self.strokeColors = decoder.decodeStringArrayForKey("s").compactMap {
            .init(hexString: $0)
        }
    }
    
    public func encode(_ encoder: EnginePostboxEncoder) {
        encoder.encodeString(self.title, forKey: "t")
        encoder.encodeInt32(self.iconColor, forKey: "i")
        encoder.encodeStringArray(self.bgColors.map { $0.hexString }, forKey: "b")
        encoder.encodeStringArray(self.strokeColors.map { $0.hexString }, forKey: "s")
    }
    
    public var id: EngineRawMediaResourceId {
        return .init("forum-topic-icon-\(title)-\(bgColors.map { $0.hexString })-\(strokeColors.map { $0.hexString })")
    }
}
