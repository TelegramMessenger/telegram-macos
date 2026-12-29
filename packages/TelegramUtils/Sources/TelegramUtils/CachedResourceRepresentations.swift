import Foundation
import FoundationUtils
import TelegramCore

private func cacheDimensions(_ size: CGSize) -> String {
    "\(Int(size.width))x\(Int(size.height))"
}

private protocol EquatableCachedRepresentation: EngineMediaResourceRepresentation, Equatable {}

extension EquatableCachedRepresentation {
    public var keepDuration: EngineCachedMediaRepresentationKeepDuration { .general }
    public func isEqual(to other: EngineRawCachedMediaResourceRepresentation) -> Bool {
        (other as? Self) == self
    }
}

public struct CachedStickerAJpegRepresentation: EquatableCachedRepresentation, EngineMediaResourceRepresentation {
    public let size: CGSize?
    public var uniqueId: String { size.map { "sticker-v3-png-\(cacheDimensions($0))" } ?? "sticker-v3-png" }
    public init(size: CGSize?) { self.size = size }
}

public struct CachedScaledImageRepresentation: EquatableCachedRepresentation {
    public let size: CGSize
    public var uniqueId: String { "scaled-image-\(cacheDimensions(size))" }
    public init(size: CGSize) { self.size = size }
}

public struct CachedVideoFirstFrameRepresentation: EquatableCachedRepresentation {
    public var uniqueId: String { "first-frame" }
    public init() {}
}

public struct CachedScaledVideoFirstFrameRepresentation: EquatableCachedRepresentation {
    public let size: CGSize
    public var uniqueId: String { "scaled-frame-\(cacheDimensions(size))" }
    public init(size: CGSize) { self.size = size }
}

public struct CachedBlurredWallpaperRepresentation: EquatableCachedRepresentation {
    public static var uniqueId: String { "blurred-wallpaper" }
    public var uniqueId: String { Self.uniqueId }
    public init() {}
}

public struct CachedAnimatedStickerRepresentation: EquatableCachedRepresentation, EngineMediaResourceRepresentation {
    public let thumb: Bool
    public let size: NSSize
    public let fitzModifier: Int32?
    public let frame: Int
    public let isVideo: Bool
    public var uniqueId: String {
        let fitz = fitzModifier.map { "-fitz\($0)" } ?? ""
        return "2animated-sticker-v18-\(thumb ? 1 : 0)-w:\(size.width)-h:\(size.height)\(fitz)-f\(frame)-m1\(isVideo)"
    }
    public init(thumb: Bool, size: NSSize, fitzModifier: Int32? = nil, frame: Int = 0, isVideo: Bool = false) {
        self.thumb = thumb
        self.size = size
        self.fitzModifier = fitzModifier
        self.frame = frame
        self.isVideo = isVideo
    }
}

public struct CachedPatternWallpaperMaskRepresentation: EquatableCachedRepresentation {
    public let size: CGSize?
    public let settings: WallpaperSettings?
    public var pattern: TelegramMediaFile?
    public var model: TelegramMediaFile?
    public var uniqueId: String {
        "-------pattern-wallpaper-mask-"
            + (size.map(cacheDimensions) ?? "")
            + (settings?.stringValue ?? "")
            + (pattern.map { "-\($0.fileId.id)" } ?? "")
            + (model.map { "-\($0.fileId.id)" } ?? "")
    }
    public init(size: CGSize? = nil, settings: WallpaperSettings? = nil, model: TelegramMediaFile? = nil, pattern: TelegramMediaFile? = nil) {
        self.size = size
        self.settings = settings
        self.model = model
        self.pattern = pattern
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size && lhs.settings == rhs.settings && lhs.pattern?.fileId == rhs.pattern?.fileId && lhs.model?.fileId == rhs.model?.fileId
    }
}

public struct CachedDiceRepresentation: EquatableCachedRepresentation {
    public let emoji: String
    public let value: String
    public let size: NSSize
    public var uniqueId: String { emoji + value + ":dice2" }
    public init(emoji: String, value: String, size: NSSize) {
        self.value = value
        self.size = size
        self.emoji = emoji
    }
}

public struct CachedSlotMachineRepresentation: EquatableCachedRepresentation {
    public let value: SlotMachineValue
    public let size: NSSize
    public var uniqueId: String { "l: \(value.left.hashValue), c: \(value.center.hashValue), c: \(value.right.hashValue) :slot1" }
    public init(value: SlotMachineValue, size: NSSize) {
        self.value = value
        self.size = size
    }
}
