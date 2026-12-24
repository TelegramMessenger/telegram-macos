import LoomGeometry
import LoomCore; import Foundation
import Strings
import SwiftSignalKit
import TelegramCore
import ColorPalette
import Postbox
import Colors
import LoomUI
import ThemeSettings
import FoundationUtils

public enum ThemeSource : Equatable {
    case local(ColorPalette, TelegramTheme?)
    case cloud(TelegramTheme)
}

private final class WallpaperCachedRecord {
    let mode: TableBackgroundMode
    let cost: Int

    init(mode: TableBackgroundMode) {
        self.mode = mode
        let image: LoomImage
        switch mode {
        case let .background(value, _, _, _), let .tiled(value): image = value
        default:
            cost = 0
            return
        }
        guard let bitmap = image.cgImage else {
            cost = 0
            return
        }
        let bytes = bitmap.bytesPerRow.multipliedReportingOverflow(by: bitmap.height)
        cost = bytes.overflow ? Int.max : bytes.partialValue
    }
}

private final class WeakWallpaperCachedRecord {
    let restoreMode: () -> TableBackgroundMode?

    init?(mode: TableBackgroundMode) {
        switch mode {
        case let .background(image, intensity, colors, rotation):
            let image = LoomImage.Weak(image)
            restoreMode = {
                image.image.map { .background(image: $0, intensity: intensity, colors: colors, rotation: rotation) }
            }
        case let .tiled(image):
            let image = LoomImage.Weak(image)
            restoreMode = { image.image.map { .tiled(image: $0) } }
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
    case emptyAvatar(PeerId, String, PlatformColor, NSSize, CGFloat, Bool, Bool)
    #if os(macOS)
    case media(Media, TransformImageArguments, CGFloat, UInt?)
    case slot(SlotMachineValue, TransformImageArguments, CGFloat)
    #endif
    case background(Wallpaper, ColorPalette, NSSize)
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
        #if os(macOS)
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
                    hasher.combine(fitz)
                }
                #endif
            }
            if let media = media.id {
                hasher.combine(media.id)
            }
            hasher.combine(transform)
            if let layout = layout {
                hasher.combine(layout)
            }
            hasher.combine(scale)
        case let .slot(slot, transform, scale):
            hasher.combine("slot")
            hasher.combine(slot)
            hasher.combine(transform)
            hasher.combine(scale)
        #endif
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
        switch (self, rhs) {
        case let (.avatar(lhsPeerId, lhsRepresentation, lhsNameColor, lhsSize, lhsScale, lhsIsForum, lhsIsMonoforum),
                  .avatar(rhsPeerId, rhsRepresentation, rhsNameColor, rhsSize, rhsScale, rhsIsForum, rhsIsMonoforum)):
            return lhsPeerId == rhsPeerId && lhsSize == rhsSize && lhsScale == rhsScale && lhsNameColor == rhsNameColor
                && lhsIsMonoforum == rhsIsMonoforum && lhsRepresentation.resource.id != rhsRepresentation.resource.id
                && lhsIsForum == rhsIsForum
        case let (.emptyAvatar(_, lhsSymbol, lhsColor, lhsSize, lhsScale, lhsIsForum, lhsIsMonoforum),
                  .emptyAvatar(_, rhsSymbol, rhsColor, rhsSize, rhsScale, rhsIsForum, rhsIsMonoforum)):
            return lhsSymbol == rhsSymbol && lhsColor == rhsColor && lhsSize == rhsSize && lhsScale == rhsScale
                && lhsIsForum == rhsIsForum && lhsIsMonoforum == rhsIsMonoforum
        #if os(macOS)
        case let (.media(lhsMedia, lhsArguments, lhsScale, lhsFlags), .media(rhsMedia, rhsArguments, rhsScale, rhsFlags)):
            guard lhsMedia.id == rhsMedia.id else { return false }
            if let lhsMap = lhsMedia as? TelegramMediaMap, let rhsMap = rhsMedia as? TelegramMediaMap,
               lhsMap.latitude != rhsMap.latitude || lhsMap.longitude != rhsMap.longitude {
                return false
            }
            return lhsArguments == rhsArguments && lhsFlags == rhsFlags && lhsScale == rhsScale
        case let (.slot(lhsValue, lhsArguments, lhsScale), .slot(rhsValue, rhsArguments, rhsScale)):
            return lhsValue == rhsValue && lhsArguments == rhsArguments && lhsScale == rhsScale
        #endif
        case let (.theme(lhsSource, lhsBubbled, lhsThumb), .theme(rhsSource, rhsBubbled, rhsThumb)):
            return lhsSource == rhsSource && lhsBubbled == rhsBubbled && lhsThumb == rhsThumb
        case let (.background(wallpaper, colors, size), .background(otherWallpaper, otherColors, otherSize)):
            guard wallpaper == otherWallpaper, colors.isDark == otherColors.isDark,
                  Int(max(size.width, size.height).rounded()) == Int(max(otherSize.width, otherSize.height).rounded()) else {
                return false
            }
            switch wallpaper {
            case .none, .builtin, .emoticon:
                return colors == otherColors
            default:
                return true
            }
        default:
            return false
        }
    }
}

private final class WallpaperCache {
    private let values = NSCache<AnyObject, WallpaperCachedRecord>()
    private let weakValues = NSCache<AnyObject, WeakWallpaperCachedRecord>()
    private let lock = NSLock()
    
    init(_ memoryLimit: Int, byteLimit: Int = 64 * 1024 * 1024) {
        values.countLimit = memoryLimit
        values.totalCostLimit = byteLimit
        weakValues.countLimit = memoryLimit
    }
    
    fileprivate func cacheImage(_ mode: TableBackgroundMode, for key:PhotoCacheKeyEntry) {
        let weakRecord = WeakWallpaperCachedRecord(mode: mode)
        let record: WallpaperCachedRecord?
        if case .background(.builtin, _, _) = key, weakRecord != nil {
            record = nil
        } else {
            record = WallpaperCachedRecord(mode: mode)
        }
        let cacheKey = key as AnyObject
        self.lock.lock()
        defer { self.lock.unlock() }
        if let weakRecord {
            self.weakValues.setObject(weakRecord, forKey: cacheKey)
        } else {
            self.weakValues.removeObject(forKey: cacheKey)
        }
        guard let record, record.cost <= self.values.totalCostLimit else {
            self.values.removeObject(forKey: cacheKey)
            return
        }
        self.values.setObject(record, forKey: cacheKey, cost: record.cost)
    }
    
    func cachedImage(for key:PhotoCacheKeyEntry) -> TableBackgroundMode? {
        let cacheKey = key as AnyObject
        self.lock.lock()
        defer { self.lock.unlock() }
        if case .background(.builtin, _, _) = key {
            return self.weakValues.object(forKey: cacheKey)?.restoreMode() ?? self.values.object(forKey: cacheKey)?.mode
        }
        let mode = values.object(forKey: cacheKey)?.mode ?? weakValues.object(forKey: cacheKey)?.restoreMode()
        if mode == nil {
            weakValues.removeObject(forKey: cacheKey)
        }
        return mode
    }
    
    func clearAll() {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.values.removeAllObjects()
        self.weakValues.removeAllObjects()
    }
}

#if os(macOS)
private typealias PictureCache = LoomScopedImageCache
#else
private final class PictureCache {
    private struct Entry {
        let image: LoomPixelImage
        let cost: Int
        var used: TimeInterval
    }

    private let countLimit: Int
    private let byteLimit: Int
    private let idleTimeout: TimeInterval
    private let lock = NSLock()
    private var entries: [Int: Entry] = [:]
    private var bytes = 0

    init(countLimit: Int, byteLimit: Int, idleTimeout: TimeInterval, closedScopeGrace: TimeInterval, volatileAfter: TimeInterval, sweepInterval: TimeInterval) {
        (self.countLimit, self.byteLimit, self.idleTimeout) = (countLimit, byteLimit, idleTimeout)
    }

    func setImage(_ image: LoomPixelImage, forKey key: Int) {
        let now = ProcessInfo.processInfo.systemUptime, cost = image.bytesPerRow * image.height
        lock.withLock {
            remove(key)
            for (key, entry) in entries where now - entry.used > idleTimeout { remove(key) }
            guard cost <= byteLimit else { return }
            entries[key] = Entry(image: image, cost: cost, used: now)
            bytes += cost
            while entries.count > countLimit || bytes > byteLimit, let oldest = entries.min(by: { $0.value.used < $1.value.used }) { remove(oldest.key) }
        }
    }

    func image(forKey key: Int) -> LoomPixelImage? {
        lock.withLock {
            guard entries[key] != nil else { return nil }
            entries[key]?.used = ProcessInfo.processInfo.systemUptime
            return entries[key]?.image
        }
    }

    func removeAll() {
        lock.withLock {
            entries.removeAll()
            bytes = 0
        }
    }

    private func remove(_ key: Int) {
        if let entry = entries.removeValue(forKey: key) { bytes -= entry.cost }
    }
}
#endif

private extension PictureCache {
    func cacheImage(_ image: LoomPixelImage, for key: PhotoCacheKeyEntry) {
        #if os(macOS)
        setImage(image, sampleBuffer: nil, forKey: key.hashValue)
        #else
        setImage(image, forKey: key.hashValue)
        #endif
    }

    func cachedImage(for key: PhotoCacheKeyEntry) -> LoomPixelImage? {
        #if os(macOS)
        return image(forKey: key.hashValue)?.0
        #else
        return image(forKey: key.hashValue)
        #endif
    }

    #if os(macOS)
    func cachedResult(for key: PhotoCacheKeyEntry, highQuality: Bool = true) -> TransformImageResult? {
        return cachedImage(for: key).map { TransformImageResult($0, highQuality) }
    }
    #endif
}

private let megabyte = 1024 * 1024

private let minute: TimeInterval = 60

private let closedScreenGrace: TimeInterval = 15

private let unusedVolatileAfter: TimeInterval = 30

private let peerPhotoCache = PictureCache(countLimit: 200, byteLimit: 8 * megabyte, idleTimeout: 10 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: unusedVolatileAfter, sweepInterval: 10)
private let wallpaperCache = WallpaperCache(20)

#if os(macOS)
private let offscreenVolatileAfter: TimeInterval = 3

private let photosCache = LoomScopedImageCache(countLimit: 200, byteLimit: 24 * megabyte, idleTimeout: 5 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: offscreenVolatileAfter, sweepInterval: offscreenVolatileAfter)
private let photoThumbsCache = LoomScopedImageCache(countLimit: 200, byteLimit: 6 * megabyte, idleTimeout: 5 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: offscreenVolatileAfter, sweepInterval: offscreenVolatileAfter)
private let themeThums = LoomScopedImageCache(countLimit: 200, byteLimit: 3 * megabyte, idleTimeout: 5 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: unusedVolatileAfter, sweepInterval: 10)

private let smallStickerPromotionLock = NSLock()
private let stickersCache = LoomScopedImageCache(countLimit: 400, byteLimit: 8 * megabyte, idleTimeout: 10 * minute, closedScopeGrace: closedScreenGrace, volatileAfter: unusedVolatileAfter, sweepInterval: 10)

private extension TelegramMediaFile {
    var isSmallStickerCacheable: Bool {
        return self.isStaticSticker || self.isAnimatedSticker || self.isVideoSticker || self.isStaticEmoji
    }
}
#endif

public func purgeImageCachesForMemoryPressure() {
    peerPhotoCache.removeAll()
    #if os(macOS)
    photosCache.removeAll()
    photoThumbsCache.removeAll()
    themeThums.removeAll()
    stickersCache.removeAll()
    #endif
    wallpaperCache.clearAll()
    clearMessageBubbleImageCache()
    #if !SHARE
    purgeBuiltinBackgroundCache()
    #endif
}

public func cachedPeerPhotoImage(_ peerId:PeerId, representation: TelegramMediaImageRepresentation, peerNameColor: PeerNameColor?, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> LoomPixelImage? {
    let entry:PhotoCacheKeyEntry = .avatar(peerId, representation, peerNameColor, size, scale, isForum, isMonoforum)
    return peerPhotoCache.cachedImage(for: entry)
}

public func cachedPeerPhoto(_ peerId:PeerId, representation: TelegramMediaImageRepresentation, peerNameColor: PeerNameColor?, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> Signal<LoomPixelImage?, NoError> {
    return .single(cachedPeerPhotoImage(peerId, representation: representation, peerNameColor: peerNameColor, size: size, scale: scale, isForum: isForum, isMonoforum: isMonoforum))
}

public func cachePeerPhoto(image:LoomPixelImage, peerId:PeerId, representation: TelegramMediaImageRepresentation, peerNameColor: PeerNameColor?, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> Signal <Void, NoError> {
    let entry:PhotoCacheKeyEntry = .avatar(peerId, representation, peerNameColor, size, scale, isForum, isMonoforum)
    return .single(peerPhotoCache.cacheImage(image, for: entry))
}

public func cachedEmptyPeerPhotoImage(_ peerId:PeerId, symbol: String, color: PlatformColor, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> LoomPixelImage? {
    let entry:PhotoCacheKeyEntry = .emptyAvatar(peerId, symbol, color, size, scale, isForum, isMonoforum)
    return peerPhotoCache.cachedImage(for: entry)
}

public func cachedEmptyPeerPhoto(_ peerId:PeerId, symbol: String, color: PlatformColor, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> Signal<LoomPixelImage?, NoError> {
    return .single(cachedEmptyPeerPhotoImage(peerId, symbol: symbol, color: color, size: size, scale: scale, isForum: isForum, isMonoforum: isMonoforum))
}

public func cacheEmptyPeerPhoto(image:LoomPixelImage, peerId:PeerId, symbol: String, color: PlatformColor, size: NSSize, scale: CGFloat, isForum: Bool, isMonoforum: Bool) -> Signal <Void, NoError> {
    let entry:PhotoCacheKeyEntry = .emptyAvatar(peerId, symbol, color, size, scale, isForum, isMonoforum)
    return .single(peerPhotoCache.cacheImage(image, for: entry))
}
#if os(macOS)
private func cachedPhoto(for entry: PhotoCacheKeyEntry, fullCache: LoomScopedImageCache) -> TransformImageResult? {
    return fullCache.cachedResult(for: entry) ?? photoThumbsCache.cachedResult(for: entry, highQuality: false)
}

private func cachePhoto(_ result: TransformImageResult, for key: @autoclosure () -> PhotoCacheKeyEntry, fullCache: @autoclosure () -> LoomScopedImageCache) {
    guard let image = result.image else { return }
    let entry = key()
    if result.highQuality {
        fullCache().cacheImage(image, for: entry)
        photoThumbsCache.removeImage(forKey: entry.hashValue)
    } else {
        photoThumbsCache.cacheImage(image, for: entry)
    }
}

public func cachedMedia(media: Media, arguments: TransformImageArguments, scale: CGFloat, positionFlags: UInt? = nil) -> Signal<TransformImageResult?, NoError> {
    let entry: PhotoCacheKeyEntry = .media(media, arguments, scale, positionFlags)
    if arguments.imageSize.width <= 60, let file = media as? TelegramMediaFile {
        if file.isStaticSticker || file.isAnimatedSticker {
            return .single(stickersCache.cachedResult(for: entry))
        }
        if file.isSmallStickerCacheable, let result = stickersCache.cachedResult(for: entry) {
            return .single(result)
        }
    }
    return .single(cachedPhoto(for: entry, fullCache: photosCache))
}

public func cachedSlot(value: SlotMachineValue, arguments: TransformImageArguments, scale: CGFloat) -> Signal<TransformImageResult?, NoError> {
    return .single(stickersCache.cachedImage(for: .slot(value, arguments, scale)).map { TransformImageResult($0, true) })
}

public func cacheMedia(_ result: TransformImageResult, media: Media, arguments: TransformImageArguments, scale: CGFloat, positionFlags: UInt? = nil) -> Void {
    guard result.image != nil else { return }
    let entry: PhotoCacheKeyEntry = .media(media, arguments, scale, positionFlags)
    if arguments.imageSize.width <= 60, let file = media as? TelegramMediaFile, file.isSmallStickerCacheable {
        smallStickerPromotionLock.lock()
        defer { smallStickerPromotionLock.unlock() }
        if result.highQuality || stickersCache.cachedImage(for: entry) == nil {
            cachePhoto(result, for: entry, fullCache: stickersCache)
        }
    } else {
        cachePhoto(result, for: entry, fullCache: photosCache)
    }
}

public func cacheSlot(_ result: TransformImageResult, value: SlotMachineValue, arguments: TransformImageArguments, scale: CGFloat) -> Void {
    if let image = result.image {
        stickersCache.cacheImage(image, for: .slot(value, arguments, scale))
    }
}
#endif

public func cacheBackground(_ result: Wallpaper, palette: ColorPalette, size: NSSize, background: TableBackgroundMode, scaleFactor: CGFloat = System.backingScale) -> Void {
    let entry:PhotoCacheKeyEntry = .background(result, palette, NSSize(width: size.width * scaleFactor, height: size.height * scaleFactor))
    wallpaperCache.cacheImage(background, for: entry)
}
public func cachedBackground(_ wallpaper: Wallpaper, palette: ColorPalette, size: NSSize, scaleFactor: CGFloat = System.backingScale) -> TableBackgroundMode? {
    return wallpaperCache.cachedImage(for: .background(wallpaper, palette, NSSize(width: size.width * scaleFactor, height: size.height * scaleFactor)))
}

#if os(macOS)
public func cachedThemeThumb(source: ThemeSource, bubbled: Bool, thumbSource: AppearanceThumbSource = .general) -> Signal<TransformImageResult?, NoError> {
    let entry: PhotoCacheKeyEntry = .theme(source, bubbled, thumbSource)
    return .single(themeThums.cachedResult(for: entry))
}

public func cacheThemeThumb(_ result: TransformImageResult, source: ThemeSource, bubbled: Bool, thumbSource: AppearanceThumbSource = .general) -> Void {
    let entry:PhotoCacheKeyEntry = .theme(source, bubbled, thumbSource)
    
    if let image = result.image {
        themeThums.cacheImage(image, for: entry)
    }
}
#endif
