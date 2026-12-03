import Foundation
import CoreGraphics
import ImageIO

public enum EditedImageExportResult: Equatable {
    case success(URL)
    case failure
}

func editImageExportToTemp(_ image: CGImage, directory: URL = URL(fileURLWithPath: NSTemporaryDirectory())) -> URL? {
    let fileExtension = image.bitmapInfo.contains(.floatComponents) ? "tiff" : "jpeg"
    let url = directory.appendingPathComponent("tg_image_\(UUID().uuidString).\(fileExtension)")
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.\(fileExtension)" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.83] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
        try? FileManager.default.removeItem(at: url)
        return nil
    }
    return url
}

func editImageCanvasGenerateImage(_ size: CGSize, colorSpace: CGColorSpace?, flipped: Bool = false, draw: (CGSize, CGContext) -> Void) -> CGImage? {
    guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1,
          size.width <= 65536, size.height <= 65536, size.width * size.height <= 100_000_000 else { return nil }
    let space = colorSpace?.model == .rgb ? colorSpace! : CGColorSpace(name: CGColorSpace.displayP3)!
    let extended = CGColorSpaceUsesExtendedRange(space)
    let bitmapInfo = extended
        ? CGBitmapInfo.byteOrder16Little.rawValue | CGBitmapInfo.floatComponents.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        : CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: extended ? 16 : 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo) else { return nil }
    context.interpolationQuality = .high
    if flipped {
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
    }
    draw(size, context)
    return context.makeImage()
}

func editImageExportRect(_ selectedRect: CGRect, selectedImageSize: CGSize, outputImageSize: CGSize) -> CGRect? {
    let values = [selectedRect.minX, selectedRect.minY, selectedRect.width, selectedRect.height,
                  selectedImageSize.width, selectedImageSize.height, outputImageSize.width, outputImageSize.height]
    guard values.allSatisfy({ $0.isFinite }), selectedRect.width > 0, selectedRect.height > 0,
          selectedImageSize.width > 0, selectedImageSize.height > 0,
          outputImageSize.width > 0, outputImageSize.height > 0 else { return nil }
    let scaleX = outputImageSize.width / selectedImageSize.width
    let scaleY = outputImageSize.height / selectedImageSize.height
    let converted = CGRect(x: selectedRect.minX * scaleX, y: selectedRect.minY * scaleY,
                           width: selectedRect.width * scaleX, height: selectedRect.height * scaleY)
    guard [converted.minX, converted.minY, converted.maxX, converted.maxY].allSatisfy({ $0.isFinite }) else { return nil }
    let clipped = converted.intersection(CGRect(origin: .zero, size: outputImageSize))
    guard !clipped.isNull, !clipped.isEmpty else { return nil }
    return clipped
}
