import IdentifiedEquatable
import Cocoa
import CoreMedia
import SwiftSignalKit
import TelegramCore
import ColorPalette
import Postbox
import TGUIKit
import ThemeSettings
import FoundationUtils

public enum ThemeSource : Equatable {
    case local(ColorPalette, TelegramTheme?)
    case cloud(TelegramTheme)
}

private final class WallpaperCachedRecord {
    public let mode:TableBackgroundMode
    public let cost: Int
    public init(mode:TableBackgroundMode) {
        self.mode = mode
        switch mode {
        case let .background(image, _, _, _, _), let .tiled(image):
            if let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let bytes = bitmap.bytesPerRow.multipliedReportingOverflow(by: bitmap.height)
                self.cost = bytes.overflow ? Int.max : bytes.partialValue
            } else {
                self.cost = 0
            }
        default:
            self.cost = 0
        }
    }
}

private final class WeakWallpaperCachedRecord {
    public let restoreMode: () -> TableBackgroundMode?

    public init?(mode: TableBackgroundMode) {
        switch mode {
        case let .background(image, intensity, colors, rotation, metadata):
            self.restoreMode = { [weak image] in
                guard let image = image else {
                    return nil
                }
                return .background(image: image, intensity: intensity, colors: colors, rotation: rotation, metadata: metadata)
            }
        case let .tiled(image):
            self.restoreMode = { [weak image] in
                guard let image = image else {
                    return nil
                }
                return .tiled(image: image)
            }
        default:
            return nil
        }
    }
}


public enum AppearanceThumbSource : Int32 {
    case general
    case widget
}

public enum PhotoCacheKeyEntry : Hashable, ValueEquatable {
    case avatar(PeerId, TelegramMediaImageRepresentation, PeerNameColor?, NSSize, CGFloat, Bool, Bool)
    case emptyAvatar(PeerId, String, NSColor, NSSize, CGFloat, Bool, Bool)
    case media(Media, TransformImageArguments, CGFloat, LayoutPositionFlags?)
    case slot(SlotMachineValue, TransformImageArguments, CGFloat)
    case platformTheme(TelegramThemeSettings, TransformImageArguments, CGFloat, LayoutPositionFlags?)
    case background(Wallpaper, ColorPalette, NSSize)
    case messageId(stableId: Int64, TransformImageArguments, CGFloat, LayoutPositionFlags)
    case theme(ThemeSource, Bool, AppearanceThumbSource)
    public func hash(into hasher: inout Hasher) {
        
        switch self {
        case let .avatar(peerId, rep, nameColor, size, scale, isForum, isMonoforum):
            hasher.combine("avatar")
            hasher.combine(rep.resource.id.hashValue)
            hasher.combine(peerId.toInt64())
            hasher.combine(size.width)
            hasher.combine(size.height)
            hasher.combine(scale)
            hasher.combine(isForum)
            hasher.combine(isMonoforum)
            if let nameColor = nameColor {
                hasher.combine("nameColor")
                hasher.combine(nameColor.rawValue)
            }
        case let .emptyAvatar(_, letters, color, size, scale, isForum, isMonoforum):
            hasher.combine("emptyAvatar")
            hasher.combine(color.hashValue)
            hasher.combine(letters)
            hasher.combine(size.width)
            hasher.combine(size.height)
            hasher.combine(scale)
            hasher.combine(isForum)
            hasher.combine(isMonoforum)
        case let .media(media, transform, scale, layout):
            hasher.combine("media")
            
            if let media = media as? TelegramMediaMap {
                hasher.combine(media.longitude)
                hasher.combine(media.latitude)
            }
            
            if let media = media as? TelegramMediaFile {
                hasher.combine(media.resource.id.stringRepresentation)
                if let size = media.resource.size {
                    hasher.combine(size)
                }
                #if !SHARE
                if let fitz = media.animatedEmojiFitzModifier {
                    hasher.combine(fitz.rawValue)
                }
                #endif
            }
            if let media = media.id {
                hasher.combine(media.id)
            }
            hasher.combine(transform)
            if let layout = layout {
                hasher.combine(layout.rawValue)
            }
            hasher.combine(scale)
        case let .slot(slot, transform, scale):
            hasher.combine("slot")
            hasher.combine(slot)
            hasher.combine(transform)
            hasher.combine(scale)
        case let .messageId(stableId, transform, scale, layout):
            hasher.combine("messageId")
            hasher.combine(stableId)
            hasher.combine(transform)
            hasher.combine(scale)
            hasher.combine(layout.rawValue)
        case let .theme(source, bubbled, thumbSource):
            hasher.combine(bubbled)
            
            switch source {
            case let .local(palette, cloud):
                hasher.combine("theme-local")
                if let settings = cloud?.effectiveSettings(for: palette) {
                    #if !SHARE
                    hasher.combine(palette.name)
                    hasher.combine(settings.desc)
                    hasher.combine(thumbSource.rawValue)
                    #endif
                } else {
                    hasher.combine(palette.name)
                    hasher.combine(palette.accent.argb)
                    hasher.combine(thumbSource.rawValue)
                }
            case let .cloud(cloud):
                hasher.combine("theme-local")
                hasher.combine(cloud.id)
                if let file = cloud.file {
                    hasher.combine(file.fileId.id)
                }
                hasher.combine(thumbSource.rawValue)
            }
        case let .platformTheme(settings, arguments, scale, layout):
            hasher.combine("platformTheme")
            #if !SHARE
            hasher.combine(settings.desc)
            hasher.combine(scale)
            hasher.combine(arguments)
            if let layout = layout {
                hasher.combine(layout.rawValue)
            }
            #endif
        case let .background(wallpaper, palette, size):
            hasher.combine("wallpaper")
            switch wallpaper {
            case .none, .builtin, .emoticon:
                hasher.combine(palette.name)
                hasher.combine(palette.colorSignature)
            default:
                break
            }
            hasher.combine(palette.isDark)
            // Key by the longest side (rounded): it is what the decode cap, and therefore the cached bitmap
            // resolution, is derived from — and it avoids spurious entries from sub-pixel float differences.
            hasher.combine(Int(max(size.width, size.height).rounded()))
            switch wallpaper {
            case .none:
                hasher.combine("none")
            case .builtin:
                hasher.combine("builtin")
            case let .color(color):
                hasher.combine("color")
                hasher.combine("\(color)")
            case let .custom(rep, blurred):
                hasher.combine("custom")
                hasher.combine("\(rep.resource.id.hashValue)")
                hasher.combine("\(blurred)")
            case let .emoticon(emoticon):
                hasher.combine("emoticon")
                hasher.combine("\(emoticon)")
            case let .file(slug, file, settings, isPattern, gift):
                hasher.combine("file")
                hasher.combine("\(slug)")
                hasher.combine("\(file.fileId.id)")
                hasher.combine("\(settings.colors)")
                hasher.combine("\(settings.blur)")
                hasher.combine("\(settings.motion)")
                hasher.combine("\(String(describing: settings.rotation))")
                if let gift {
                    hasher.combine(gift.slug)
                }
                hasher.combine("\(isPattern)")
            case let .image(reps, settings):
                hasher.combine("image")
                for rep in reps {
                    hasher.combine("\(rep.resource.id.hashValue)")
                }
                hasher.combine("\(settings.colors)")
                hasher.combine("\(settings.blur)")
                hasher.combine("\(settings.motion)")
                hasher.combine("\(String(describing: settings.rotation))")
            case let .gradient(id, colors, rotation):
                hasher.combine("gradient")
                hasher.combine("\(String(describing: id))")
                hasher.combine("\(colors)")
                hasher.combine("\(String(describing: rotation))")
            }
        }
    }
    
    public func isValueEqual(to rhs: PhotoCacheKeyEntry) -> Bool {
        let lhs = self
        switch lhs {
        case let .avatar(lhsPeerId, lhsRepresentation, lhsNameColor, lhsSize, lhsScale, lhsIsForum, lhsIsMonoforum):
            if case let .avatar(rhsPeerId, rhsRepresentation, rhsNameColor, rhsSize, rhsScale, rhsIsForum, rhsIsMonoforum) = rhs {
                if lhsPeerId != rhsPeerId {
                    return false
                }
                if lhsSize != rhsSize {
                    return false
                }
                if lhsScale != rhsScale {
                    return false
                }
                if lhsNameColor != rhsNameColor {
                    return false
                }
                if lhsIsMonoforum != rhsIsMonoforum {
                    return false
                }
                if lhsRepresentation.resource.id == rhsRepresentation.resource.id  {
                    return false
                }
                if lhsIsForum != rhsIsForum {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .emptyAvatar(_, symbol, color, size, scale, isForum, isMonoforum):
            if case .emptyAvatar(_, symbol, color, size, scale, isForum, isMonoforum) = rhs {
                return true
            } else {
                return false
            }
        case let .media(lhsMedia, lhsSize, lhsScale, lhsPositionFlags):
            if case let .media(rhsMedia, rhsSize, rhsScale, rhsPositionFlags) = rhs {
                if lhsMedia.id != rhsMedia.id {
                    return false
                }
                if let lhsMedia = lhsMedia as? TelegramMediaMap, let rhsMedia = rhsMedia as? TelegramMediaMap {
                    if lhsMedia.latitude != rhsMedia.latitude || lhsMedia.longitude != rhsMedia.longitude {
                        return false
                    }
                }
                if lhsSize != rhsSize {
                    return false
                }
                if lhsPositionFlags != rhsPositionFlags {
                    return false
                }
                if lhsScale != rhsScale {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .slot(value, size, scale):
            if case .slot(value, size, scale) = rhs {
                return true
            } else {
                return false
            }
        case let .messageId(stableId, size, scale, positionFlags):
            if case .messageId(stableId, size, scale, positionFlags) = rhs {
                return true
            } else {
                return false
            }
        case let .theme(source, bubbled, thumbSource):
            if case .theme(source, bubbled, thumbSource) = rhs {
                return true
            } else {
                return false
            }
        case let .platformTheme(settings, arguments, scale, position):
            if case .platformTheme(settings, arguments, scale, position) = rhs {
                return true
            } else {
                return false
            }
        case let .background(wallpaper, colors, size):
            if case let .background(otherWallpaper, otherColors, otherSize) = rhs {
                guard wallpaper == otherWallpaper, colors.isDark == otherColors.isDark, Int(max(size.width, size.height).rounded()) == Int(max(otherSize.width, otherSize.height).rounded()) else {
                    return false
                }
                switch wallpaper {
                case .none, .builtin, .emoticon:
                    return colors == otherColors
                default:
                    return true
                }
            } else {
                return false
            }
        }
    }
}


private final class WallpaperCacheKey: NSObject {
    let entry: PhotoCacheKeyEntry

    init(_ entry: PhotoCacheKeyEntry) {
        self.entry = entry
    }

    override var hash: Int {
        return entry.hashValue
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? WallpaperCacheKey else {
            return false
        }
        return entry == other.entry
    }
}

private class WallpaperCache {
    public let memoryLimit:Int
    private var values:NSCache<WallpaperCacheKey, WallpaperCachedRecord> = NSCache()
    private let weakValues = NSCache<WallpaperCacheKey, WeakWallpaperCachedRecord>()
    private let lock = NSLock()
    
    public init(_ memoryLimit:Int = 100, byteLimit: Int = 64 * 1024 * 1024) {
        self.memoryLimit = memoryLimit
        self.values.countLimit = memoryLimit
        self.values.totalCostLimit = byteLimit
        self.weakValues.countLimit = memoryLimit
    }
    
    fileprivate func cacheImage(_ mode: TableBackgroundMode, for key:PhotoCacheKeyEntry) {
        let record = WallpaperCachedRecord(mode: mode)
        let cacheKey = WallpaperCacheKey(key)
        self.lock.lock()
        defer { self.lock.unlock() }
        if let weakRecord = WeakWallpaperCachedRecord(mode: mode) {
            self.weakValues.setObject(weakRecord, forKey: cacheKey)
        } else {
            self.weakValues.removeObject(forKey: cacheKey)
        }
        guard record.cost <= self.values.totalCostLimit else {
            self.values.removeObject(forKey: cacheKey)
            return
        }
        self.values.setObject(record, forKey: cacheKey, cost: record.cost)
    }
    
    public func cachedImage(for key:PhotoCacheKeyEntry) -> TableBackgroundMode? {
        let cacheKey = WallpaperCacheKey(key)
        self.lock.lock()
        defer { self.lock.unlock() }
        if let mode = self.values.object(forKey: cacheKey)?.mode {
            return mode
        }
        if let mode = self.weakValues.object(forKey: cacheKey)?.restoreMode() {
            return mode
        }
        self.weakValues.removeObject(forKey: cacheKey)
        return nil
    }
    
    public func clearAll() {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.values.removeAllObjects()
        self.weakValues.removeAllObjects()
    }
}


private extension ScopedImageCache {
    func cacheImage(_ image: CGImage, sampleBuffer: CMSampleBuffer?, for key: PhotoCacheKeyEntry) {
        setImage(image, sampleBuffer: sampleBuffer, forKey: key.hashValue)
    }

    func cachedImage(for key: PhotoCacheKeyEntry) -> (CGImage, CMSampleBuffer?)? {
        return image(forKey: key.hashValue)
    }

    func clearAll() {
        removeAll()
    }
}


private let megabyte = 1024 * 1024

private let minute: TimeInterval = 60

private let closedScreenGrace: TimeInterval = 15

private let unusedVolatileAfter: TimeInterval = 30

private let peerPhotoCache = ScopedImageCache(countLimit: 200, byteLimit: 8 * megabyte, idleTimeout: 10 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: unusedVolatileAfter, sweepInterval: 10)
private let offscreenVolatileAfter: TimeInterval = 3

private let photosCache = ScopedImageCache(countLimit: 200, byteLimit: 24 * megabyte, idleTimeout: 5 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: offscreenVolatileAfter, sweepInterval: offscreenVolatileAfter)
private let photoThumbsCache = ScopedImageCache(countLimit: 200, byteLimit: 6 * megabyte, idleTimeout: 5 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: offscreenVolatileAfter, sweepInterval: offscreenVolatileAfter)
private let gridPhotosCache = ScopedImageCache(countLimit: 200, byteLimit: 24 * megabyte, idleTimeout: 5 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: offscreenVolatileAfter, sweepInterval: offscreenVolatileAfter)
private let themeThums = ScopedImageCache(countLimit: 200, byteLimit: 3 * megabyte, idleTimeout: 5 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: unusedVolatileAfter, sweepInterval: 10)
private let wallpaperCache = WallpaperCache(20)

private let smallStickerPromotionLock = NSLock()
private let stickersCache = ScopedImageCache(countLimit: 400, byteLimit: 8 * megabyte, idleTimeout: 10 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: unusedVolatileAfter, sweepInterval: 10)


private extension TelegramMediaFile {
    var isSmallStickerCacheable: Bool {
        return self.isStaticSticker || self.isAnimatedSticker || self.isVideoSticker || self.isStaticEmoji
    }
}

public func purgeImageCachesForMemoryPressure() {
    peerPhotoCache.clearAll()
    photosCache.clearAll()
    photoThumbsCache.clearAll()
    gridPhotosCache.clearAll()
    themeThums.clearAll()
    stickersCache.clearAll()
    wallpaperCache.clearAll()
    clearMessageBubbleImageCache()
    #if !SHARE
    purgeBuiltinBackgroundCache()
    #endif
}

public func cachedPeerPhotoImage(_ peerId:PeerId, representation: TelegramMediaImageRepresentation, peerNameColor: PeerNameColor?, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> CGImage? {
    let entry:PhotoCacheKeyEntry = .avatar(peerId, representation, peerNameColor, size, scale, isForum, isMonoforum)
    return peerPhotoCache.cachedImage(for: entry)?.0
}

public func cachedPeerPhoto(_ peerId:PeerId, representation: TelegramMediaImageRepresentation, peerNameColor: PeerNameColor?, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> Signal<CGImage?, NoError> {
    return .single(cachedPeerPhotoImage(peerId, representation: representation, peerNameColor: peerNameColor, size: size, scale: scale, isForum: isForum, isMonoforum: isMonoforum))
}

public func cachePeerPhoto(image:CGImage, peerId:PeerId, representation: TelegramMediaImageRepresentation, peerNameColor: PeerNameColor?, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> Signal <Void, NoError> {
    let entry:PhotoCacheKeyEntry = .avatar(peerId, representation, peerNameColor, size, scale, isForum, isMonoforum)
    return .single(peerPhotoCache.cacheImage(image, sampleBuffer: nil, for: entry))
}

public func cachedEmptyPeerPhotoImage(_ peerId:PeerId, symbol: String, color: NSColor, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> CGImage? {
    let entry:PhotoCacheKeyEntry = .emptyAvatar(peerId, symbol, color, size, scale, isForum, isMonoforum)
    return peerPhotoCache.cachedImage(for: entry)?.0
}

public func cachedEmptyPeerPhoto(_ peerId:PeerId, symbol: String, color: NSColor, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> Signal<CGImage?, NoError> {
    return .single(cachedEmptyPeerPhotoImage(peerId, symbol: symbol, color: color, size: size, scale: scale, isForum: isForum, isMonoforum: isMonoforum))
}

public func cacheEmptyPeerPhoto(image:CGImage, peerId:PeerId, symbol: String, color: NSColor, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> Signal <Void, NoError> {
    let entry:PhotoCacheKeyEntry = .emptyAvatar(peerId, symbol, color, size, scale, isForum, isMonoforum)
    return .single(peerPhotoCache.cacheImage(image, sampleBuffer: nil, for: entry))
}
public func cachedMedia(media: Media, arguments: TransformImageArguments, scale: CGFloat, positionFlags: LayoutPositionFlags? = nil) -> Signal<TransformImageResult?, NoError> {
    let entry:PhotoCacheKeyEntry = .media(media, arguments, scale, positionFlags)
    let value: (CGImage, CMSampleBuffer?)?
    var full: Bool = false
    
    let smallFile = arguments.imageSize.width <= 60 ? media as? TelegramMediaFile : nil
    if let smallFile, smallFile.isStaticSticker || smallFile.isAnimatedSticker {
        value = stickersCache.cachedImage(for: entry)
        full = true
    } else if let smallFile, smallFile.isSmallStickerCacheable, let image = stickersCache.cachedImage(for: entry) {
        value = image
        full = true
    } else if let image = photosCache.cachedImage(for: entry) {
        value = image
        full = true
    } else {
        value = photoThumbsCache.cachedImage(for: entry)
    }
    if let value = value {
        return .single(TransformImageResult(value.0, full, value.1))
    } else {
        return .single(nil)
    }
}

public func cachedGridMedia(media: Media, arguments: TransformImageArguments, scale: CGFloat) -> Signal<TransformImageResult?, NoError> {
    let entry: PhotoCacheKeyEntry = .media(media, arguments, scale, nil)
    if let value = gridPhotosCache.cachedImage(for: entry) {
        return .single(TransformImageResult(value.0, true, value.1))
    } else if let value = photoThumbsCache.cachedImage(for: entry) {
        return .single(TransformImageResult(value.0, false, value.1))
    } else {
        return .single(nil)
    }
}

public func cacheGridMedia(_ result: TransformImageResult, media: Media, arguments: TransformImageArguments, scale: CGFloat) {
    guard let image = result.image else {
        return
    }
    let entry: PhotoCacheKeyEntry = .media(media, arguments, scale, nil)
    if result.highQuality {
        gridPhotosCache.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
        photoThumbsCache.removeImage(forKey: entry.hashValue)
    } else {
        photoThumbsCache.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
    }
}

public func cachedSlot(value: SlotMachineValue, arguments: TransformImageArguments, scale: CGFloat) -> Signal<TransformImageResult?, NoError> {
    let entry:PhotoCacheKeyEntry = .slot(value, arguments, scale)
    let value: CGImage? = stickersCache.cachedImage(for: entry)?.0
    let full: Bool = value != nil
    if let value = value {
        return .single(TransformImageResult(value, full))
    } else {
        return .single(nil)
    }
}

public func cachedMedia(media: TelegramThemeSettings, arguments: TransformImageArguments, scale: CGFloat, positionFlags: LayoutPositionFlags? = nil) -> Signal<TransformImageResult?, NoError> {
    let entry:PhotoCacheKeyEntry = .platformTheme(media, arguments, scale, positionFlags)
    let value: (CGImage, CMSampleBuffer?)?
    var full: Bool = false
    
    if let image = photosCache.cachedImage(for: entry) {
        value = image
        full = true
    } else {
        value = nil
    }
    if let value = value {
        return .single(TransformImageResult(value.0, full, value.1))
    } else {
        return .single(nil)
    }
}

public func cachedMedia(messageId: Int64, arguments: TransformImageArguments, scale: CGFloat, positionFlags: LayoutPositionFlags? = nil) -> Signal<TransformImageResult?, NoError> {
    let entry:PhotoCacheKeyEntry = .messageId(stableId: messageId, arguments, scale, positionFlags ?? [])
    let value: (CGImage, CMSampleBuffer?)?
    var full: Bool = false
    if let image = photosCache.cachedImage(for: entry) {
        value = image
        full = true
    } else {
        value = photoThumbsCache.cachedImage(for: entry)
    }
    if let value = value {
        return .single(TransformImageResult(value.0, full, value.1))
    } else {
        return .single(nil)
    }
}

public func cacheMedia(_ result: TransformImageResult, media: Media, arguments: TransformImageArguments, scale: CGFloat, positionFlags: LayoutPositionFlags? = nil) -> Void {
    if let image = result.image {
        let entry:PhotoCacheKeyEntry = .media(media, arguments, scale, positionFlags)
        if arguments.imageSize.width <= 60, let file = media as? TelegramMediaFile, file.isSmallStickerCacheable {
            smallStickerPromotionLock.lock()
            defer { smallStickerPromotionLock.unlock() }
            if result.highQuality {
                stickersCache.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
                photoThumbsCache.removeImage(forKey: entry.hashValue)
            } else if stickersCache.cachedImage(for: entry) == nil {
                photoThumbsCache.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
            }
        } else if !result.highQuality {
            photoThumbsCache.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
        } else {
            photosCache.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
            photoThumbsCache.removeImage(forKey: entry.hashValue)
        }
    }
}

public func cacheSlot(_ result: TransformImageResult, value: SlotMachineValue, arguments: TransformImageArguments, scale: CGFloat) -> Void {
    if let image = result.image {
        stickersCache.cacheImage(image, sampleBuffer: nil, for: .slot(value, arguments, scale))
    }
}

public func cacheMedia(_ result: TransformImageResult, media: TelegramThemeSettings, arguments: TransformImageArguments, scale: CGFloat, positionFlags: LayoutPositionFlags? = nil) -> Void {
    if let image = result.image {
        let entry:PhotoCacheKeyEntry = .platformTheme(media, arguments, scale, positionFlags)
        photosCache.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
    }
}


public func cacheBackground(_ result: Wallpaper, palette: ColorPalette, size: NSSize, background: TableBackgroundMode, scaleFactor: CGFloat = System.backingScale) -> Void {
    let entry:PhotoCacheKeyEntry = .background(result, palette, NSSize(width: size.width * scaleFactor, height: size.height * scaleFactor))
    wallpaperCache.cacheImage(background, for: entry)
}
public func cachedBackground(_ wallpaper: Wallpaper, palette: ColorPalette, size: NSSize, scaleFactor: CGFloat = System.backingScale) -> TableBackgroundMode? {
    return wallpaperCache.cachedImage(for: .background(wallpaper, palette, NSSize(width: size.width * scaleFactor, height: size.height * scaleFactor)))
}


public func cacheMedia(_ result: TransformImageResult, messageId: Int64, arguments: TransformImageArguments, scale: CGFloat, positionFlags: LayoutPositionFlags? = nil) -> Void {
    
    if let image = result.image {
        let entry:PhotoCacheKeyEntry = .messageId(stableId: messageId, arguments, scale, positionFlags ?? [])
        if !result.highQuality {
            photoThumbsCache.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
        } else {
            photosCache.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
            photoThumbsCache.removeImage(forKey: entry.hashValue)
        }
    }
}

public func cachedThemeThumb(source: ThemeSource, bubbled: Bool, thumbSource: AppearanceThumbSource = .general) -> Signal<TransformImageResult?, NoError> {
    let entry:PhotoCacheKeyEntry = .theme(source, bubbled, thumbSource)
    if let value = themeThums.cachedImage(for: entry) {
        return .single(TransformImageResult(value.0, true, value.1))
    } else {
        return .single(nil)
    }
}

public func cacheThemeThumb(_ result: TransformImageResult, source: ThemeSource, bubbled: Bool, thumbSource: AppearanceThumbSource = .general) -> Void {
    let entry:PhotoCacheKeyEntry = .theme(source, bubbled, thumbSource)
    
    if let image = result.image {
        themeThums.cacheImage(image, sampleBuffer: result.sampleBuffer, for: entry)
    }
}
