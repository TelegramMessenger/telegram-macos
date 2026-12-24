#if os(macOS)
import Foundation; import LoomCore; import LoomUI
import SwiftSignalKit
import libwebp

private func scaledImage(_ image: LoomPixelImage, side: Int = 512, outline: Bool = false) -> LoomPixelImage? {
    let sticker = SubjectSticker(width: image.width, height: image.height, side: side, outline: outline)
    let size = CGSize(width: sticker.canvasWidth, height: sticker.canvasHeight)
    var picture = LoomPictureDrawing(size: size, space: LoomColorSpace(name: LoomColorSpace.sRGB))
    picture.draw(image, in: CGRect(x: sticker.inset, y: sticker.inset, width: sticker.width, height: sticker.height), quality: .high)
    return outline ? picture.image(adjusting: SubjectSticker.outline) : picture.image()
}

public func stickerWebP(from image: LoomPixelImage) -> (data: Data, size: CGSize)? {
    guard let scaled = scaledImage(image), let data = convertToWebP(scaled, 90) else { return nil }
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
            stickerImage(outline: outline).flatMap { convertToWebP($0, 90) }
        }
    }

    private static let subjectQueue = Queue(name: "org.telegram.Vision.subject", qos: .userInitiated)
    
    static func prewarmSubjectLifting() {
        documentClient.prewarmSubjectLifting()
    }

    static func liftSubject(_ cgImage: LoomPixelImage, at point: CGPoint?) -> Signal<Subject?, NoError> {
        return Signal { subscriber in
            let cgImage = limitedImage(cgImage, maxSide: 2560)
            let request = documentClient.liftSubject(image: cgImage, point: point, completion: { result in
                subscriber.putNext(result.map { Subject(image: $0.image, rect: $0.rect) })
                subscriber.putCompletion()
            })
            return ActionDisposable {
                request.cancel()
            }
        } |> runOn(subjectQueue)
    }

    private static func limitedImage(_ image: LoomPixelImage, maxSide: Int) -> LoomPixelImage {
        guard max(image.width, image.height) > maxSide else { return image }
        return scaledImage(image, side: maxSide) ?? image
    }
}
#endif
