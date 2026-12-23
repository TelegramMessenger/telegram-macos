import BoundedMemory
import Foundation
import DocumentMessages
import DocumentRecords

public enum DocumentRecognitionPixels {
    static func snapshot(_ image: CGImage) -> DocumentMappedData? {
        let rgba = CGImageAlphaInfo.premultipliedLast.rawValue
        let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.decode == nil, !image.isMask,
              [rgba, rgba | CGBitmapInfo.byteOrder32Big.rawValue, bgra].contains(image.bitmapInfo.rawValue),
              image.colorSpace == CGColorSpaceCreateDeviceRGB(),
              image.bytesPerRow == image.width * 4,
              DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow),
              let source = image.dataProvider?.data, CFDataGetLength(source) == image.bytesPerRow * image.height,
              let result = DocumentMappedData(snapshot: source) else { return nil }
        return result
    }

    public static func valid(_ pixels: NSData, offset: Int, width: Int, height: Int, bytesPerRow: Int) -> Bool {
        DocumentPixelMapping.isValid(length: pixels.length, offset: offset, width: width, height: height, bytesPerRow: bytesPerRow, page: Int(getpagesize()))
    }
}

public typealias DocumentRecognitionImage = CGImage
