import Foundation
import CoreGraphics
import CoreVideo
import VideoToolbox

func raster(_ image: CGImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    bytes.withUnsafeMutableBytes {
        let context = CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return bytes
}
for matrix in [kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_601_4] {
    var storage: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, nil, &storage) == kCVReturnSuccess)
    let source = storage!
    CVBufferSetAttachment(source, kCVImageBufferYCbCrMatrixKey, matrix, .shouldPropagate)
    CVBufferSetAttachment(source, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(source, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
    let attachments = CVBufferGetAttachments(source, .shouldPropagate)!
    let colorSpace = CVImageBufferCreateColorSpaceFromAttachments(attachments)!.takeRetainedValue()
    CVBufferSetAttachment(source, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
    CVPixelBufferLockBaseAddress(source, [])
    let bytes = CVPixelBufferGetBaseAddress(source)!.assumingMemoryBound(to: UInt8.self)
    for row in 0 ..< 1080 {
        for column in 0 ..< 1920 {
            let offset = row * CVPixelBufferGetBytesPerRow(source) + column * 4
            bytes[offset] = 100; bytes[offset + 1] = 150; bytes[offset + 2] = 125; bytes[offset + 3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(source, [])
    let native = MediaDecodeImages.thumbnailImage(source)
    let expected = raster(native!)
    let actual = raster(MediaDecodeImages.firstFrameImage(source, transform: .identity, aspect: 1, maximumSize: CGSize(width: 800, height: 800))!)
    let maximum = zip(expected.prefix(4), actual.prefix(4)).map { abs(Int($0) - Int($1)) }.max()!
    print("matrix", matrix, "native", Array(expected.prefix(4)), "reduced", Array(actual.prefix(4)), "max", maximum)
    fflush(stdout)
    precondition(maximum <= 2, "Reduction changes native color conversion")
}
