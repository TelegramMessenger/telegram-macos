import ImageBoxBlur
import ImageDecodeXPC
import Foundation; import LoomCore; import PlatformServices
import SwiftSignalKit
import TelegramCore
import LoomUI
import RangeSet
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
            
            var result: [Int: Data] = [:]
            for i in 0 ..< representations.count {
                if let scaledImage = LoomRaster.image(in: representations[i].dimensions.size.bounds, scale: 1.0, flipped: false, space: deviceColorSpace, draw: { $0.draw(image, in: representations[i].dimensions.size.bounds) }) {
                    result[i] = Platform.current.jpegData(scaledImage, quality: 0.6) ?? Data()
                }
            }
            return result
    }
}

public func blurredImage(_ image: LoomPixelImage, radius: CGFloat, iterations: Int = 3) -> LoomPixelImage? {
    blurredImage(image, radius: radius, iterations: iterations, accelerator: Platform.current as? PlatformBoxBlurring)
}

func blurredImage(_ image: LoomPixelImage, radius: CGFloat, iterations: Int, accelerator: PlatformBoxBlurring?) -> LoomPixelImage? {
    guard let plan = BoxBlurPlan(radius: Double(radius), iterations: iterations), image.dataProvider != nil else { return nil }
    let width = image.width
    let height = image.height
    if width <= 0 || height <= 0 || radius <= 0 { return image }
    guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, let colorSpace = image.colorSpace else { return nil }
    if plan.isIdentity { return image }
    if let result = accelerator?.boxBlurredImage(image, boxSize: UInt32(plan.boxSize), iterations: plan.iterations) {
        return result
    }
    let rowBytes = image.bytesPerRow
    guard width <= rowBytes / 4,
          let data = image.dataProvider?.data as Data?, height <= data.count / rowBytes,
          let pixels = plan.apply(to: Array(data.prefix(rowBytes * height)), width: width, height: height, rowBytes: rowBytes),
          let provider = CGDataProvider(data: Data(pixels) as CFData) else {
        return nil
    }
    return LoomPixelImage(width: width, height: height, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: 32, bytesPerRow: rowBytes, space: colorSpace, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent)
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
