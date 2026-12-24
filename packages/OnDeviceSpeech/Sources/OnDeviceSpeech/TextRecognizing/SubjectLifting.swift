import Foundation; import LoomCore; import LoomUI
import PlatformServices
#if os(macOS)
import MacPixels
import SwiftSignalKit
#else
import Colors
#endif

@available(macOS 10.15, *)
public final class TextRecognizing {}

private func scaledImage(_ image: LoomPixelImage, side: Int = 512, outline: Bool = false) -> LoomPixelImage? {
    let sticker = SubjectSticker(width: image.width, height: image.height, side: side, outline: outline)
    let size = CGSize(width: sticker.canvasWidth, height: sticker.canvasHeight)
    var picture = LoomPictureDrawing(size: size, space: LoomColorSpace(name: LoomColorSpace.sRGB))
    picture.draw(image, in: CGRect(x: sticker.inset, y: sticker.inset, width: sticker.width, height: sticker.height), quality: .high)
    return outline ? picture.image(adjusting: SubjectSticker.outline) : picture.image()
}

private func encoded(_ sticker: LoomPixelImage) -> Data? {
    PlatformWebP.encode(PlatformImage(sticker), quality: 90)
}

public func stickerWebP(from image: LoomPixelImage) -> (data: Data, size: CGSize)? {
    guard let scaled = scaledImage(image), let data = encoded(scaled) else { return nil }
    return (data, scaled.pixelSize)
}

@available(macOS 14.0, *)
public extension TextRecognizing {

    struct Subject {
        public let image: LoomPixelImage
        public let rect: CGRect
        
        public func stickerImage(outline: Bool = false) -> LoomPixelImage? {
            scaledImage(image, outline: outline)
        }

        public func stickerData(outline: Bool = false) -> Data? {
            stickerImage(outline: outline).flatMap(encoded)
        }
    }
}

#if os(macOS)
@available(macOS 14.0, *)
public extension TextRecognizing {
    private static let subjectQueue = Queue(name: "org.telegram.Vision.subject", qos: .userInitiated)
    
    static func prewarmSubjectLifting() {
        documentClient.prewarmSubjectLifting()
    }

    static func liftSubject(_ cgImage: LoomPixelImage, at point: CGPoint?) -> Signal<Subject?, NoError> {
        return Signal { subscriber in
            let cgImage = max(cgImage.width, cgImage.height) > 2560 ? scaledImage(cgImage, side: 2560) ?? cgImage : cgImage
            let request = documentClient.liftSubject(image: PlatformImage(cgImage), point: point, completion: { result in
                subscriber.putNext(result.flatMap { result in result.image.cgImage.map { Subject(image: $0, rect: result.rect) } })
                subscriber.putCompletion()
            })
            return ActionDisposable {
                request.cancel()
            }
        } |> runOn(subjectQueue)
    }
}
#endif
