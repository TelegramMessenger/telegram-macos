import ImageDecodeXPC
import DocumentXPC
import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import TGUIKit
import ThemeSettings
import TelegramUtils
import ColorPalette
import ImageIO
import Cocoa
import ApiCredentials

public enum WallpaperCacheSource : Equatable {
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

public func moveWallpaperToCache(postbox: Postbox, resource: TelegramMediaResource, reference: WallpaperReference?, settings: WallpaperSettings, source: WallpaperCacheSource = .basic) -> Signal<String, NoError> {
    let resourceData: Signal<MediaResourceData, NoError>
    if source == .pattern  {
        resourceData = postbox.mediaBox.cachedResourceRepresentation(resource, representation: CachedPatternWallpaperMaskRepresentation(size: nil, settings: settings), complete: true)
    } else if case let .gift(gift) = source  {
        resourceData = postbox.mediaBox.cachedResourceRepresentation(resource, representation: CachedPatternWallpaperMaskRepresentation(size: nil, settings: settings, model: gift.file, pattern: gift.pattern), complete: true)
    } else if settings.blur {
        resourceData = postbox.mediaBox.cachedResourceRepresentation(resource, representation: CachedBlurredWallpaperRepresentation(), complete: true)
    } else {
        resourceData = postbox.mediaBox.resourceData(resource)
    }
    
    
    var fetch: [Signal<FetchResourceSourceType, FetchResourceError>] = []
    
    fetch.append(fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .wallpaper(wallpaper: reference, resource: resource), reportResultStatus: true))
    
    if case let .gift(gift) = source, let file = gift.file, let pattern = gift.pattern {
        fetch.append(fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: file.resource), reportResultStatus: true))
        fetch.append(fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: pattern.resource), reportResultStatus: true))
    }
    
    let signal: Signal<FetchResourceSourceType, FetchResourceError> = combineLatest(fetch) |> mapToSignal { values in
        return .single(values.allSatisfy({ $0 == .local }) ? .local : .remote)
    }
   
    return combineLatest(signal |> `catch` { _ in
        return .single(.local)
    }, resourceData) |> mapToSignal { _, data in
        if data.complete {
            return moveWallpaperToCache(postbox: postbox, path: data.storagePath, resource: resource, settings: settings, gift: source.gift)
        } else {
            return .complete()
        }
    }
}

public func moveWallpaperToCache(postbox: Postbox, wallpaper: Wallpaper) -> Signal<Wallpaper, NoError> {
    switch wallpaper {
    case let .image(reps, settings):
        return moveWallpaperToCache(postbox: postbox, resource: largestImageRepresentation(reps)!.resource, reference: nil, settings: settings, source: .basic) |> map { _ in return wallpaper}
    case let .custom(representation, blurred):
        return moveWallpaperToCache(postbox: postbox, resource: representation.resource, reference: nil, settings: WallpaperSettings(blur: blurred), source: .basic) |> map { _ in return wallpaper}
    case let .file(slug, file, settings, isPattern, gift):
        return moveWallpaperToCache(postbox: postbox, resource: file.resource, reference: .slug(slug), settings: settings, source: gift != nil ? .gift(gift!) : isPattern ? .pattern : .basic) |> map { _ in return wallpaper}
    default:
       return .single(wallpaper)
    }
}

public func imageWithEightBitChannels(_ image: CGImage) -> CGImage? {
    guard image.bitsPerComponent > 8, !image.bitmapInfo.contains(.floatComponents) else {
        return nil
    }
    let space = (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()
}

private func wallpaperImage(_ image: CGImage, draw: (CGSize, CGContext) -> Void) -> CGImage? {
    let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bytesPerRow: 0, space: space, bitmapInfo: image.bitmapInfo.rawValue) else { return nil }
    draw(CGSize(width: image.width, height: image.height), context)
    return context.makeImage()
}

public func imageChannelDepth(atPath path: String) -> Int? {
    if let header = MediaBoxContent.read(path: path, offset: 0, count: 33), let depth = pngHeaderChannelDepth(header) {
        return depth
    }
    guard let data = MediaBoxContent.read(path: path), let source = remoteImageSourceCreateWithData(data as CFData, nil), let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
        return nil
    }
    return properties[kCGImagePropertyDepth] as? Int
}

func pngHeaderChannelDepth(_ header: Data) -> Int? {
    let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52]
    guard header.count >= 25, header.prefix(signature.count).elementsEqual(signature) else {
        return nil
    }
    let depth = Int(header[header.startIndex + 24])
    return [1, 2, 4, 8, 16].contains(depth) ? depth : nil
}

@discardableResult
public func rewritePNGWithEightBitChannels(atPath path: String) -> Bool {
    guard let depth = imageChannelDepth(atPath: path), depth > 8 else {
        return false
    }
    guard let data = MediaBoxContent.read(path: path), let image = isolatedCGImage(data: data, preservingSourceColorSpace: true), !image.bitmapInfo.contains(.floatComponents) else {
        return false
    }
    let encoded = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(encoded as CFMutableData, kUTTypePNG, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(destination, imageWithEightBitChannels(image) ?? image, nil)
    guard CGImageDestinationFinalize(destination) else {
        return false
    }
    return MediaBoxContent.write(encoded as Data, to: path)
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

public func moveWallpaperToCache(postbox: Postbox, path: String, resource: TelegramMediaResource, settings: WallpaperSettings, gift: StarGift.UniqueGift? = nil) -> Signal<String, NoError> {
    return Signal { subscriber in
        
        let wallpapers = ApiEnvironment.containerURL!.appendingPathComponent("Wallpapers").path
        try? FileManager.default.createDirectory(at: URL(fileURLWithPath: wallpapers), withIntermediateDirectories: true, attributes: nil)
        
        var out = wallpapers + "/" + resource.id.stringRepresentation + "\(settings.stringValue)" + "_isDark__0"
        if let gift {
            out += "-\(gift.slug)"
        }
        out += ".png"
        

        if !FileManager.default.fileExists(atPath: out), let data = MediaBoxContent.read(path: path) {
            MediaBoxContent.write(data, to: out)
        }
        rewritePNGWithEightBitChannels(atPath: out)
        
        let image = MediaBoxContent.read(path: out).flatMap { NSImage(isolatedData: $0, preservingSourceColorSpace: true) }
        
        var outDark = wallpapers + "/" + resource.id.stringRepresentation + "\(settings.stringValue)" + "_isDark__1"
        if let gift {
            outDark += "-\(gift.slug)"
        }
        outDark += ".png"
        
        let darkUrl = URL(fileURLWithPath: outDark)
        
        if !FileManager.default.fileExists(atPath: outDark), let image {
            
            let intense = CGFloat(abs(settings.intensity ?? 0)) / 100
            var cgImage = image._cgImage
            var type: CFString = kUTTypeJPEG
            if settings.colors.count > 1 {
                cgImage = wallpaperImage(image._cgImage!, draw: { size, ctx in
                    ctx.clear(size.bounds)
                    ctx.setFillColor(NSColor.black.cgColor)
                    ctx.fill(size.bounds)
                    ctx.clip(to: size.bounds, mask: image._cgImage!)
                    
                    ctx.clear(size.bounds)
                    ctx.setFillColor(NSColor.black.withAlphaComponent(1 - intense).cgColor)
                    ctx.fill(size.bounds)
                })
                type = kUTTypePNG
            } else if intense > 0 {
                cgImage = wallpaperImage(image._cgImage!, draw: { size, ctx in
                    ctx.clear(size.bounds)
                    ctx.draw(image._cgImage!, in: size.bounds)
                    
                    ctx.setFillColor(NSColor.black.withAlphaComponent(1 - intense).cgColor)
                    ctx.fill(size.bounds)
                })
                type = kUTTypeJPEG
            }
            if cgImage?.bitmapInfo.contains(.floatComponents) == true { type = kUTTypeTIFF }
            let darkData = NSMutableData()
            if let image = cgImage, let colorDestination = CGImageDestinationCreateWithData(darkData as CFMutableData, type, 1, nil) {
                CGImageDestinationSetProperties(colorDestination, [:] as CFDictionary)
                
                let colorQuality: Float = 0.7
                
                let options = NSMutableDictionary()
                options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                
                CGImageDestinationAddImage(colorDestination, image, options as CFDictionary)
                if CGImageDestinationFinalize(colorDestination) {
                    MediaBoxContent.write(darkData as Data, to: darkUrl.path)
                }
            }
        }
        
        if let gift, let image, let data = MediaBoxContent.read(path: postbox.mediaBox.resourceStoragePath(resource)) {
            let request = DocumentClient.fast.wallpaperSVG(data: data, size: image.size, render: false) { value in
                if let json = value?.metadata?.jsonData() {
                    let path = wallpapers + "/" + resource.id.stringRepresentation + "\(settings.stringValue)-\(gift.slug)-metadata.json"
                    let _ = MediaBoxContent.write(json, to: path)
                }
                subscriber.putNext(out)
                subscriber.putCompletion()
            }
            return ActionDisposable { request.cancel() }
        }

        subscriber.putNext(out)
        
        subscriber.putCompletion()
        return EmptyDisposable
        
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
}
