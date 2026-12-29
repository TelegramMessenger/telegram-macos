import ImageDecodeXPC
import TelegramCore
import SwiftSignalKit
import ThemeSettings
import TelegramUtils
import PlatformServices
import WallpaperCacheCore
import Foundation
import ApiCredentials

enum WallpaperCacheSource : Equatable {
    case basic
    case pattern
    case gift(StarGift.UniqueGift)
    
    public var gift: StarGift.UniqueGift? {
        switch self {
        case let .gift(gift):
            return gift
        default:
            return nil
        }
    }
}

func moveWallpaperToCache(engine: TelegramEngine, resource: TelegramMediaResource, reference: WallpaperReference?, settings: WallpaperSettings, source: WallpaperCacheSource = .basic) -> Signal<String, NoError> {
    let wrapped = EngineMediaResource(resource)
    let resourceData: Signal<EngineMediaResource.ResourceData, NoError>
    if source == .pattern  {
        resourceData = engine.resources.cachedRepresentation(resource: wrapped, representation: CachedPatternWallpaperMaskRepresentation(size: nil, settings: settings), complete: true)
    } else if case let .gift(gift) = source  {
        resourceData = engine.resources.cachedRepresentation(resource: wrapped, representation: CachedPatternWallpaperMaskRepresentation(size: nil, settings: settings, model: gift.file, pattern: gift.pattern), complete: true)
    } else if settings.blur {
        resourceData = engine.resources.cachedRepresentation(resource: wrapped, representation: CachedBlurredWallpaperRepresentation(), complete: true)
    } else {
        resourceData = engine.resources.data(resource: wrapped)
    }

    var fetch: [Signal<EngineFetchResourceSourceType, EngineFetchResourceError>] = []
    
    fetch.append(engine.resources.fetch(reference: .wallpaper(wallpaper: reference, resource: resource), userLocation: .other, userContentType: .other, reportResultStatus: true))
    
    if case let .gift(gift) = source, let file = gift.file, let pattern = gift.pattern {
        fetch.append(engine.resources.fetch(reference: .standalone(resource: file.resource), userLocation: .other, userContentType: .other, reportResultStatus: true))
        fetch.append(engine.resources.fetch(reference: .standalone(resource: pattern.resource), userLocation: .other, userContentType: .other, reportResultStatus: true))
    }
    
    let signal: Signal<EngineFetchResourceSourceType, EngineFetchResourceError> = combineLatest(fetch) |> mapToSignal { values in
        return .single(values.allSatisfy({ $0 == .local }) ? .local : .remote)
    }
   
    return combineLatest(signal |> `catch` { _ in
        return .single(.local)
    }, resourceData) |> mapToSignal { _, data in
        if data.isComplete {
            return moveWallpaperToCache(path: data.storagePath, resource: resource, settings: settings, gift: source.gift)
        } else {
            return .complete()
        }
    }
}

public func moveWallpaperToCache(engine: TelegramEngine, wallpaper: Wallpaper) -> Signal<Wallpaper, NoError> {
    switch wallpaper {
    case let .image(reps, settings):
        return moveWallpaperToCache(engine: engine, resource: largestImageRepresentation(reps)!.resource, reference: nil, settings: settings, source: .basic) |> map { _ in return wallpaper}
    case let .custom(representation, blurred):
        return moveWallpaperToCache(engine: engine, resource: representation.resource, reference: nil, settings: WallpaperSettings(blur: blurred), source: .basic) |> map { _ in return wallpaper}
    case let .file(slug, file, settings, isPattern, gift):
        return moveWallpaperToCache(engine: engine, resource: file.resource, reference: .slug(slug), settings: settings, source: gift != nil ? .gift(gift!) : isPattern ? .pattern : .basic) |> map { _ in return wallpaper}
    default:
       return .single(wallpaper)
    }
}

func imageChannelDepth(atPath path: String) -> Int? {
    if let header = EngineMediaBoxContent.read(path: path, offset: 0, count: 33), let depth = pngHeaderChannelDepth(header) {
        return depth
    }
    return EngineMediaBoxContent.read(path: path).flatMap { isolatedImageChannelDepth(data: $0) }
}

@discardableResult
func rewritePNGWithEightBitChannels(atPath path: String) -> Bool {
    guard let depth = imageChannelDepth(atPath: path), depth > 8 else {
        return false
    }
    guard let data = EngineMediaBoxContent.read(path: path),
          let image = isolatedPlatformImage(data: data, preservingSourceColorSpace: true), !image.storage.hasFloatingPointComponents,
          let encoded = Platform.current.pngData((image.storage.eightBitChannels() ?? image).storage.identity) else { return false }
    return EngineMediaBoxContent.write(encoded, to: path)
}

@discardableResult
public func migrateWallpapersToEightBitChannels(directory: String? = nil) -> Int {
    guard let directory = directory ?? ApiEnvironment.containerURL?.appendingPathComponent("Wallpapers").path else {
        return 0
    }
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
    var rewritten = 0
    for file in files where file.hasSuffix(".png") {
        if rewritePNGWithEightBitChannels(atPath: directory + "/" + file) {
            rewritten += 1
        }
    }
    return rewritten
}

func moveWallpaperToCache(path: String, resource: TelegramMediaResource, settings: WallpaperSettings, gift: StarGift.UniqueGift? = nil) -> Signal<String, NoError> {
    return Signal { subscriber in
        
        let wallpapers = ApiEnvironment.containerURL!.appendingPathComponent("Wallpapers").path
        try? FileManager.default.createDirectory(at: URL(fileURLWithPath: wallpapers), withIntermediateDirectories: true, attributes: nil)
        
        let base = wallpapers + "/" + resource.id.stringRepresentation + "\(settings.stringValue)_isDark__"
        let suffix = (gift.map { "-" + $0.slug } ?? "") + ".png"
        let out = base + "0" + suffix
        WallpaperCacheFiles.prepare(light: out, dark: base + "1" + suffix,
            exists: { FileManager.default.fileExists(atPath: $0) }, source: { EngineMediaBoxContent.read(path: path) },
            read: { EngineMediaBoxContent.read(path: $0) }, write: { _ = EngineMediaBoxContent.write($0, to: $1) },
            normalize: { _ = rewritePNGWithEightBitChannels(atPath: $0) }) { data in
            guard var image = isolatedPlatformImage(data: data, preservingSourceColorSpace: true) else { return nil }
            let intensity = CGFloat((settings.intensity ?? 0).magnitude) / 100
            let isPattern = settings.colors.count > 1
            if isPattern || intensity > 0 {
                guard let shaded = image.storage.blackOverlay(opacity: 1 - intensity, asMask: isPattern) else { return nil }
                image = shaded
            }
            switch WallpaperCacheEncoding(isPattern: isPattern, floatingPoint: image.storage.hasFloatingPointComponents) {
            case .png: return Platform.current.pngData(image.storage.identity)
            case .tiff: return Platform.current.tiffData(image.storage.identity)
            case .jpeg: return Platform.current.jpegData(image.storage.identity, quality: 0.7, preservingColorProfile: true)
            }
        }
        subscriber.putNext(out)
        
        subscriber.putCompletion()
        return EmptyDisposable
        
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
}
