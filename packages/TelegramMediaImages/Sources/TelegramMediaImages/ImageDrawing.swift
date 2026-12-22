import ImageBoxBlur
import ImageDecodeXPC
import CoreServices; import Foundation; import LoomCore
import SwiftSignalKit
import TelegramCore
import LoomUI
import Accelerate
import RangeSet
import ImageIO
import FoundationUtils
import TelegramUtils
import TelegramTheme

public func mapResourceToAvatarSizes(engine: TelegramEngine, resource: EngineMediaResource, representations: [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> {
    return engine.account.postbox.mediaBox.resourceData(resource._asResource())
        |> take(1)
        |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
        |> map { data -> [Int: Data] in
            guard data.complete, let image = data.read().flatMap({ isolatedCGImage(data: $0) }) else {
                return [:]
            }
            
            let options = NSMutableDictionary()
            options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
            
            let colorQuality: Float = 0.6
            options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
            
            var result: [Int: Data] = [:]
            for i in 0 ..< representations.count {
                if let scaledImage = LoomRaster.image(in: representations[i].dimensions.size.bounds, scale: 1.0, flipped: false, space: deviceColorSpace, draw: { $0.draw(image, in: representations[i].dimensions.size.bounds) }) {
                    
                    let mutableData: CFMutableData = NSMutableData() as CFMutableData
                    if let colorDestination = CGImageDestinationCreateWithData(mutableData, kUTTypeJPEG, 1, options) {
                        CGImageDestinationSetProperties(colorDestination, nil)
                        
                        CGImageDestinationAddImage(colorDestination, scaledImage, options as CFDictionary)
                        if CGImageDestinationFinalize(colorDestination) {
                           
                        }
                    }
                    
                    result[i] = mutableData as Data
                }
            }
            return result
    }
}

public func blurredImage(_ image: CGImage, radius: CGFloat, iterations: Int = 3) -> CGImage? {
    guard image.dataProvider?.data != nil else {
        return nil
    }
    
    if image.width <= 0 || image.height <= 0 || radius <= 0 {
        return image
    }
    
    var boxSize = UInt32(radius)
    if boxSize % 2 == 0 {
        boxSize += 1
    }
    
    guard image.bitsPerPixel == 32, let colorSpace = image.colorSpace else {
        return nil
    }
    if #available(macOS 10.15, *) {
        return acceleratedBoxBlurredImage(image, colorSpace: colorSpace, boxSize: boxSize, iterations: iterations)
    } else {
        return portableBoxBlurredImage(image, colorSpace: colorSpace, boxSize: Int(boxSize), iterations: iterations)
    }
}

@available(macOS 10.15, *)
private func acceleratedBoxBlurredImage(_ image: CGImage, colorSpace: CGColorSpace, boxSize: UInt32, iterations: Int) -> CGImage? {
    guard let format = vImage_CGImageFormat(bitsPerComponent: image.bitsPerComponent, bitsPerPixel: 32, colorSpace: colorSpace, bitmapInfo: image.bitmapInfo, renderingIntent: image.renderingIntent),
          var source = try? vImage_Buffer(cgImage: image, format: format) else {
        return nil
    }
    guard var target = try? vImage_Buffer(width: Int(source.width), height: Int(source.height), bitsPerPixel: format.bitsPerPixel) else {
        source.free()
        return nil
    }
    defer {
        source.free()
        target.free()
    }
    for _ in 0 ..< iterations {
        guard vImageBoxConvolve_ARGB8888(&source, &target, nil, 0, 0, boxSize, boxSize, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else {
            return nil
        }
        swap(&source, &target)
    }
    return try? source.createCGImage(format: format)
}

func portableBoxBlurredImage(_ image: CGImage, colorSpace: CGColorSpace, boxSize: Int, iterations: Int) -> CGImage? {
    let width = image.width
    let height = image.height
    let rowBytes = image.bytesPerRow
    guard width > 0, height > 0, image.bitsPerPixel == 32, rowBytes >= width * 4, rowBytes <= Int.max / height, let data = image.dataProvider?.data as Data?, data.count >= rowBytes * height else {
        return nil
    }
    var pixels = [UInt8](data.prefix(rowBytes * height))
    for _ in 0 ..< iterations {
        guard let next = boxBlurPass(pixels, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize) else { return nil }
        pixels = next
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData) else {
        return nil
    }
    return CGImage(width: width, height: height, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: 32, bytesPerRow: rowBytes, space: colorSpace, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent)
}

public func prepareTextAttachments(_ attachments: [FileWrapper]) -> Signal<[URL], NoError> {
    return Signal { subscriber in
        
        let cancelled = Atomic<Bool>(value: false)
        
        resourcesQueue.async {
            var urls:[URL] = []

            for fileWrapper in attachments {
                if cancelled.with({ $0 }) {
                    for url in urls {
                        try? FileManager.default.removeItem(at: url)
                    }
                    subscriber.putCompletion()
                    return
                }
                if fileWrapper.isRegularFile {
                    if let data = fileWrapper.regularFileContents {
                        if let fileName = fileWrapper.filename {
                            let path = NSTemporaryDirectory() + fileName
                            var newPath = path
                            var i:Int = 0
                            let stem = path.nsstring.deletingPathExtension
                            let pathExt = path.nsstring.pathExtension
                            while FileManager.default.fileExists(atPath: newPath) {
                                newPath = pathExt.isEmpty ? "\(stem)\(i)" : "\(stem)\(i).\(pathExt)"
                                i += 1
                            }
                            let url = URL(fileURLWithPath: newPath)
                            do {
                                try data.write(to: url)
                                urls.append(url)
                            } catch {}
                        }
                    }
                }
            }
            subscriber.putNext(urls)
            subscriber.putCompletion()
        }
        
        return ActionDisposable {
            _ = cancelled.swap(true)
        }
    } |> runOn(prepareQueue)
}
