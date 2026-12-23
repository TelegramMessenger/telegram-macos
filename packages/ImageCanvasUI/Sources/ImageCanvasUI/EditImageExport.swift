import Foundation
import LoomAppKit

public enum EditedImageExportResult: Equatable {
    case success(URL)
    case failure
}

func editImageExportToTemp(_ image: CGImage, directory: URL = URL(fileURLWithPath: NSTemporaryDirectory())) -> URL? {
    let isFloat = image.bitmapInfo.contains(.floatComponents)
    let url = directory.appendingPathComponent("tg_image_\(UUID().uuidString).\(isFloat ? "tiff" : "jpeg")")
    guard let data = isFloat ? Platform.current.tiffData(image) : Platform.current.jpegData(image, quality: 0.83),
          (try? data.write(to: url, options: .atomic)) != nil else { return nil }
    return url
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
