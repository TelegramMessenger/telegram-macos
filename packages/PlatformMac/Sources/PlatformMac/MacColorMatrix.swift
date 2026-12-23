import Accelerate
import CoreGraphics
import CoreVideo
import PlatformServices

extension MacPlatform {
    public func mapChroma8(from source: AnyObject, to target: AnyObject, table: [UInt8]) -> Bool {
        guard table.count == 256, source !== target,
              CFGetTypeID(source) == CVPixelBufferGetTypeID(), CFGetTypeID(target) == CVPixelBufferGetTypeID() else { return false }
        let input = source as! CVPixelBuffer
        let output = target as! CVPixelBuffer
        let format = CVPixelBufferGetPixelFormatType(input)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
              CVPixelBufferGetPixelFormatType(output) == format,
              CVPixelBufferGetPlaneCount(input) == 2, CVPixelBufferGetPlaneCount(output) == 2 else { return false }
        let width = CVPixelBufferGetWidthOfPlane(input, 1)
        let height = CVPixelBufferGetHeightOfPlane(input, 1)
        let inputStride = CVPixelBufferGetBytesPerRowOfPlane(input, 1)
        let outputStride = CVPixelBufferGetBytesPerRowOfPlane(output, 1)
        guard width > 0, height > 0, width <= min(inputStride, outputStride) / 2,
              CVPixelBufferGetWidthOfPlane(output, 1) == width, CVPixelBufferGetHeightOfPlane(output, 1) == height,
              CVPixelBufferLockBaseAddress(input, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(input, .readOnly) }
        guard CVPixelBufferLockBaseAddress(output, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let from = CVPixelBufferGetBaseAddressOfPlane(input, 1), let to = CVPixelBufferGetBaseAddressOfPlane(output, 1) else { return false }
        var sourcePlane = vImage_Buffer(data: from, height: vImagePixelCount(height), width: vImagePixelCount(width * 2), rowBytes: inputStride)
        var targetPlane = vImage_Buffer(data: to, height: vImagePixelCount(height), width: vImagePixelCount(width * 2), rowBytes: outputStride)
        return vImageTableLookUp_Planar8(&sourcePlane, &targetPlane, table, vImage_Flags(kvImageNoFlags)) == kvImageNoError
    }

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
