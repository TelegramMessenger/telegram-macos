import ApiCredentials
import Foundation
import ImageDecodeXPC
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramRust
import TelegramUtils
import ThemeSettings

enum WallpaperCacheSource: Equatable {
    case basic, pattern, gift(StarGift.UniqueGift)
    var gift: StarGift.UniqueGift? { if case let .gift(gift) = self { gift } else { nil } }
}

func moveWallpaperToCache(engine: TelegramEngine, resource: TelegramMediaResource, reference: WallpaperReference?, settings: WallpaperSettings, source: WallpaperCacheSource = .basic) -> Signal<String, NoError> {
    let wrapped = EngineMediaResource(resource)
    let resourceData: Signal<EngineMediaResource.ResourceData, NoError>
    switch source {
    case .pattern:
        resourceData = engine.resources.cachedRepresentation(resource: wrapped, representation: CachedPatternWallpaperMaskRepresentation(size: nil, settings: settings), complete: true)
    case let .gift(gift):
        resourceData = engine.resources.cachedRepresentation(resource: wrapped, representation: CachedPatternWallpaperMaskRepresentation(size: nil, settings: settings, model: gift.file, pattern: gift.pattern), complete: true)
    case .basic where settings.blur:
        resourceData = engine.resources.cachedRepresentation(resource: wrapped, representation: CachedBlurredWallpaperRepresentation(), complete: true)
    case .basic:
        resourceData = engine.resources.data(resource: wrapped)
    }
    var fetch = [engine.resources.fetch(reference: .wallpaper(wallpaper: reference, resource: resource), userLocation: .other, userContentType: .other, reportResultStatus: true)]
    if case let .gift(gift) = source, let file = gift.file, let pattern = gift.pattern {
        fetch.append(engine.resources.fetch(reference: .standalone(resource: file.resource), userLocation: .other, userContentType: .other, reportResultStatus: true))
        fetch.append(engine.resources.fetch(reference: .standalone(resource: pattern.resource), userLocation: .other, userContentType: .other, reportResultStatus: true))
    }
    let ready: Signal<EngineFetchResourceSourceType, NoError> = combineLatest(fetch) |> map { $0.allSatisfy { $0 == .local } ? .local : .remote } |> `catch` { _ in .single(.local) }
    return combineLatest(ready, resourceData) |> mapToSignal { _, data in
        data.isComplete ? moveWallpaperToCache(path: data.storagePath, resource: resource, settings: settings, gift: source.gift) : .complete()
    }
}

public func moveWallpaperToCache(engine: TelegramEngine, wallpaper: Wallpaper) -> Signal<Wallpaper, NoError> {
    switch wallpaper {
    case let .image(reps, settings):
        return moveWallpaperToCache(engine: engine, resource: largestImageRepresentation(reps)!.resource, reference: nil, settings: settings) |> map { _ in wallpaper }
    case let .custom(representation, blurred):
        return moveWallpaperToCache(engine: engine, resource: representation.resource, reference: nil, settings: WallpaperSettings(blur: blurred)) |> map { _ in wallpaper }
    case let .file(slug, file, settings, isPattern, gift):
        return moveWallpaperToCache(engine: engine, resource: file.resource, reference: .slug(slug), settings: settings, source: gift.map(WallpaperCacheSource.gift) ?? (isPattern ? .pattern : .basic)) |> map { _ in wallpaper }
    default:
        return .single(wallpaper)
    }
}

func pngChannelDepth(_ header: Data) -> Int? {
    let bytes = Array(header)
    var depth: [UInt8] = [0]
    return telegram_png_dimensions(0, bytes, bytes.count, &depth, 1) == TELEGRAM_RUST_DONE ? Int(depth[0]) : nil
}

func imageChannelDepth(atPath path: String) -> Int? {
    if let header = EngineMediaBoxContent.read(path: path, offset: 0, count: 33), let depth = pngChannelDepth(header) {
        return depth
    }
    return EngineMediaBoxContent.read(path: path).flatMap { isolatedImageChannelDepth(data: $0) }
}

@discardableResult
func rewritePNGWithEightBitChannels(atPath path: String) -> Bool {
    guard let depth = imageChannelDepth(atPath: path), depth > 8 else { return false }
    guard let data = EngineMediaBoxContent.read(path: path),
          let image = isolatedPlatformImage(data: data, preservingSourceColorSpace: true), !image.storage.hasFloatingPointComponents,
          let encoded = Platform.current.pngData((image.storage.eightBitChannels() ?? image).storage.identity) else { return false }
    return EngineMediaBoxContent.write(encoded, to: path)
}

@discardableResult
public func migrateWallpapersToEightBitChannels(directory: String? = nil) -> Int {
    guard let directory = directory ?? ApiEnvironment.containerURL?.appendingPathComponent("Wallpapers").path else { return 0 }
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
    return files.reduce(0) { $0 + ($1.hasSuffix(".png") && rewritePNGWithEightBitChannels(atPath: directory + "/" + $1) ? 1 : 0) }
}

func wallpaperCachePlan(directory: String, resourceId: String, settingsValue: String, giftSlug: String?, colorCount: Int, intensity: Int32?) -> (light: String, dark: String, isPattern: Bool, applyOverlay: Bool, opacity: CGFloat)? {
    var input: [UInt8] = [0]
    input.append(counted: directory.utf8)
    input.append(counted: resourceId.utf8)
    input.append(counted: settingsValue.utf8)
    input.append(counted: (giftSlug ?? "").utf8)
    input.append(littleEndian: UInt32(colorCount))
    if let intensity {
        input.append(1)
        input.append(littleEndian: intensity)
    } else {
        input.append(0)
    }
    guard let out = telegram_images_file_header(2, input, input.count).bytes else { return nil }
    var reader = TelegramRustReader(out)
    guard let flags = reader.u8(), let opacity = reader.f64(), let light = reader.string(), let dark = reader.string() else { return nil }
    return (light, dark, (flags & 1) != 0, (flags & 2) != 0, CGFloat(opacity))
}

func moveWallpaperToCache(path: String, resource: TelegramMediaResource, settings: WallpaperSettings, gift: StarGift.UniqueGift? = nil) -> Signal<String, NoError> {
    Signal { subscriber in
        let wallpapers = ApiEnvironment.containerURL!.appendingPathComponent("Wallpapers").path
        let manager = FileManager.default
        try? manager.createDirectory(at: URL(fileURLWithPath: wallpapers), withIntermediateDirectories: true, attributes: nil)
        guard let plan = wallpaperCachePlan(directory: wallpapers, resourceId: resource.id.stringRepresentation, settingsValue: settings.stringValue, giftSlug: gift?.slug, colorCount: settings.colors.count, intensity: settings.intensity) else {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        if !manager.fileExists(atPath: plan.light), let original = EngineMediaBoxContent.read(path: path) {
            _ = EngineMediaBoxContent.write(original, to: plan.light)
        }
        _ = rewritePNGWithEightBitChannels(atPath: plan.light)
        if !manager.fileExists(atPath: plan.dark), let lightData = EngineMediaBoxContent.read(path: plan.light), var image = isolatedPlatformImage(data: lightData, preservingSourceColorSpace: true) {
            let shaded = plan.applyOverlay ? image.storage.blackOverlay(opacity: plan.opacity, asMask: plan.isPattern) : image
            if let shaded {
                image = shaded
                let format = telegram_images_file_header(2, [1, plan.isPattern ? 1 : 0, image.storage.hasFloatingPointComponents ? 1 : 0], 3).bytes?.first
                let encoded = format == 0 ? Platform.current.pngData(image.storage.identity)
                    : format == 2 ? Platform.current.tiffData(image.storage.identity)
                    : Platform.current.jpegData(image.storage.identity, quality: 0.7, preservingColorProfile: true)
                if let encoded { _ = EngineMediaBoxContent.write(encoded, to: plan.dark) }
            }
        }
        subscriber.putNext(plan.light)
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
}
