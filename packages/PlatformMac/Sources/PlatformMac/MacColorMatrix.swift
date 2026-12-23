import Accelerate
import CoreGraphics
import CoreVideo
import PlatformServices

extension MacPlatform {
    public func multiplyColors(of nativeBitmap: AnyObject, by matrix: PlatformColorMatrix) -> Bool {
        switch CFGetTypeID(nativeBitmap) {
        case CGContext.typeID: return multiply(nativeBitmap as! CGContext, by: matrix)
        case CVPixelBufferGetTypeID(): return multiply(nativeBitmap as! CVPixelBuffer, by: matrix)
        default: return false
        }
    }

    private func multiply(_ context: CGContext, by matrix: PlatformColorMatrix) -> Bool {
        guard context.bitsPerPixel == 32, context.bitsPerComponent == 8, !context.bitmapInfo.contains(.floatComponents), let data = context.data else { return false }
        let littleEndian = context.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue == CGBitmapInfo.byteOrder32Little.rawValue
        let channels: [Int]
        switch context.alphaInfo {
        case .premultipliedFirst, .first, .noneSkipFirst:
            guard littleEndian else { return false }
            channels = [2, 1, 0]
        case .premultipliedLast, .last, .noneSkipLast:
            guard !littleEndian else { return false }
            channels = [0, 1, 2]
        default: return false
        }
        var pixels = vImage_Buffer(data: data, height: vImagePixelCount(context.height), width: vImagePixelCount(context.width), rowBytes: context.bytesPerRow)
        return multiply(&pixels, by: matrix.coefficients(channels: channels))
    }

    private func multiply(_ buffer: CVPixelBuffer, by matrix: PlatformColorMatrix) -> Bool {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let data = CVPixelBufferGetBaseAddress(buffer) else { return false }
        var pixels = vImage_Buffer(data: data, height: vImagePixelCount(CVPixelBufferGetHeight(buffer)), width: vImagePixelCount(CVPixelBufferGetWidth(buffer)), rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        return multiply(&pixels, by: matrix.coefficients(channels: [2, 1, 0]))
    }

    private func multiply(_ pixels: inout vImage_Buffer, by coefficients: [Int16]) -> Bool {
        let flags = pixels.width * pixels.height > 256 * 256 ? kvImageNoFlags : kvImageDoNotTile
        return vImageMatrixMultiply_ARGB8888(&pixels, &pixels, coefficients, PlatformColorMatrix.divisor, nil, nil, vImage_Flags(flags)) == kvImageNoError
    }
}
