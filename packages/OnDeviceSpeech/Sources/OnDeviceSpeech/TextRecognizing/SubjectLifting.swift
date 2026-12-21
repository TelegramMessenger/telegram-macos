import Foundation
import CoreImage
import SwiftSignalKit
import libwebp

private func scaledImage(_ image: CGImage, side: Int, inset: Int = 0) -> (image: CGImage, colorSpace: CGColorSpace)? {
    let scale = CGFloat(side - inset * 2) / CGFloat(max(1, max(image.width, image.height)))
    let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
    let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width + inset * 2, height: height + inset * 2, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: inset, y: inset, width: width, height: height))
    return context.makeImage().map { ($0, colorSpace) }
}

public func stickerWebP(from image: CGImage) -> (data: Data, size: CGSize)? {
    guard let scaled = scaledImage(image, side: 512)?.image, let data = convertToWebP(scaled, 90) else {
        return nil
    }
    return (data: data, size: CGSize(width: scaled.width, height: scaled.height))
}

@available(macOS 14.0, *)
public extension TextRecognizing {

    struct Subject {
        public let image: CGImage
        public let rect: CGRect
        
        public func stickerImage(outline: Bool = false) -> CGImage? {
            let inset = outline ? 10 : 0
            guard let (scaled, colorSpace) = scaledImage(image, side: 512, inset: inset) else {
                return nil
            }
            return outline ? Subject.outlined(scaled, width: CGFloat(inset), colorSpace: colorSpace) : scaled
        }

        public func stickerData(outline: Bool = false) -> Data? {
            guard let image = stickerImage(outline: outline) else {
                return nil
            }
            return convertToWebP(image, 90)
        }

        private static func outlined(_ image: CGImage, width: CGFloat, colorSpace: CGColorSpace) -> CGImage? {
            let input = CIImage(cgImage: image)
            let extent = input.extent
            let dilated = input.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: width]).cropped(to: extent)
            let border = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: extent).applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: dilated])
            let context = CIContext(options: [.workingColorSpace: colorSpace, .outputColorSpace: colorSpace])
            return context.createCGImage(input.composited(over: border), from: extent)
        }
    }

    private static let subjectQueue = Queue(name: "org.telegram.Vision.subject", qos: .userInitiated)
    
    static func prewarmSubjectLifting() {
        documentClient.prewarmSubjectLifting()
    }

    static func liftSubject(_ cgImage: CGImage, at point: CGPoint?) -> Signal<Subject?, NoError> {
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

    private static func limitedImage(_ image: CGImage, maxSide: Int) -> CGImage {
        let side = max(image.width, image.height)
        guard side > maxSide else {
            return image
        }
        return scaledImage(image, side: maxSide)?.image ?? image
    }
}
