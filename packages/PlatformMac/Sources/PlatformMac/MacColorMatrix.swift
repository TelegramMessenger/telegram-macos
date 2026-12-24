import Accelerate
import AssetBytes
import CoreGraphics
import CoreVideo
import IOSurface
import PlatformServices

extension MacPlatform {
    public func makeVideoTransfer() -> PlatformVideoTransfer? { MacVideoTransfer()?.transfer }
    public func makeVideoFramePool() -> PlatformVideoFramePool? { MacVideoFramePool() }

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
        case IOSurfaceGetTypeID(): return multiply(nativeBitmap as! IOSurface, by: matrix)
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

    private func multiply(_ surface: IOSurface, by matrix: PlatformColorMatrix) -> Bool {
        guard surface.planeCount == 0, surface.bytesPerElement == 4, surface.pixelFormat == kCVPixelFormatType_32BGRA else { return false }
        let width = surface.width, height = surface.height, bytesPerRow = surface.bytesPerRow
        let length = bytesPerRow.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, width <= bytesPerRow / 4, !length.overflow, length.partialValue <= surface.allocationSize,
              surface.lock(options: [], seed: nil) == KERN_SUCCESS else { return false }
        defer { surface.unlock(options: [], seed: nil) }
        var pixels = vImage_Buffer(data: surface.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
        return multiply(&pixels, by: matrix.coefficients(channels: [2, 1, 0]))
    }

    private func multiply(_ pixels: inout vImage_Buffer, by coefficients: [Int16]) -> Bool {
        let flags = pixels.width * pixels.height > 256 * 256 ? kvImageNoFlags : kvImageDoNotTile
        return vImageMatrixMultiply_ARGB8888(&pixels, &pixels, coefficients, PlatformColorMatrix.divisor, nil, nil, vImage_Flags(flags)) == kvImageNoError
    }
}

private final class MacVideoFramePool: PlatformVideoFramePool {
    private struct Key: Equatable {
        let width: Int
        let height: Int
        let format: OSType
    }

    private var pools: [(Key, CVPixelBufferPool)] = []

    func filtered(_ source: AnyObject, tinted: Bool, neutral: Bool, process: (PlatformVideoFilter, AnyObject) -> Bool) -> AnyObject? {
        guard CFGetTypeID(source) == CVPixelBufferGetTypeID() else { return nil }
        let input = source as! CVPixelBuffer
        let width = CVPixelBufferGetWidth(input), height = CVPixelBufferGetHeight(input)
        guard (1 ... 8192).contains(width), (1 ... 8192).contains(height), width <= 16_777_216 / height else { return nil }
        let format = CVPixelBufferGetPixelFormatType(input)
        let layout: PlatformVideoFilter.Format
        switch format {
        case kCVPixelFormatType_32BGRA: layout = .bgra
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: layout = .biplanar8
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange: layout = .biplanar10
        default: layout = .other
        }
        guard let operation = PlatformVideoFilter(format: layout, tinted: tinted, hdr: isHDR(input)) else { return nil }
        let planar = operation == .chroma8 || operation == .chroma10
        let key = Key(width: width, height: height, format: planar ? format : kCVPixelFormatType_32BGRA)
        guard let target = buffer(key) else { return nil }
        if operation != .convertToBGRA {
            let bytes = planar ? (operation == .chroma10 ? 2 : 1) : 4
            guard withPlane(input, target, plane: planar ? 0 : nil, bytes: bytes, { from, to in
                vImageCopyBuffer(&from, &to, bytes, vImage_Flags(kvImageDoNotTile))
            }) else { return nil }
        }
        if planar && neutral {
            let wide = operation == .chroma10
            guard withPlane(input, target, plane: 1, bytes: wide ? 2 : 1, { _, to in
                wide ? vImageOverwriteChannelsWithScalar_Planar16U(0x8000, &to, vImage_Flags(kvImageDoNotTile))
                     : vImageOverwriteChannelsWithScalar_Planar8(0x80, &to, vImage_Flags(kvImageDoNotTile))
            }) else { return nil }
        } else if !process(operation, target) {
            return nil
        }
        CVBufferPropagateAttachments(input, target)
        return target
    }

    private func isHDR(_ buffer: CVPixelBuffer) -> Bool {
        let value = CVBufferGetAttachment(buffer, kCVImageBufferTransferFunctionKey, nil)?.takeUnretainedValue() as? String
        return value == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String || value == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String
    }

    private func buffer(_ key: Key) -> CVPixelBuffer? {
        let pool: CVPixelBufferPool
        if let match = pools.first(where: { $0.0 == key }) {
            pool = match.1
        } else {
            let attributes: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: key.format, kCVPixelBufferWidthKey: key.width,
                                               kCVPixelBufferHeightKey: key.height, kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
            var created: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 3] as CFDictionary, attributes as CFDictionary, &created) == kCVReturnSuccess, let created else { return nil }
            if pools.count == 2 { pools.removeFirst() }
            pools.append((key, created))
            pool = created
        }
        var result: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &result) == kCVReturnSuccess else { return nil }
        return result
    }

    func mapChroma16(from source: AnyObject, to target: AnyObject, table: [UInt16]) -> Bool {
        guard table.count == 65536, source !== target, CFGetTypeID(source) == CVPixelBufferGetTypeID(),
              CFGetTypeID(target) == CVPixelBufferGetTypeID() else { return false }
        let input = source as! CVPixelBuffer, output = target as! CVPixelBuffer
        let format = CVPixelBufferGetPixelFormatType(input)
        guard format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
              CVPixelBufferGetPixelFormatType(output) == format else { return false }
        return withPlane(input, output, plane: 1, bytes: 2) { from, to in
            vImageLookupTable_Planar16(&from, &to, table, vImage_Flags(kvImageNoFlags))
        }
    }

    private func withPlane(_ input: CVPixelBuffer, _ output: CVPixelBuffer, plane: Int?, bytes: Int,
                           _ apply: (inout vImage_Buffer, inout vImage_Buffer) -> vImage_Error) -> Bool {
        guard CVPixelBufferLockBaseAddress(input, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(input, .readOnly) }
        guard CVPixelBufferLockBaseAddress(output, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        func view(_ frame: CVPixelBuffer) -> vImage_Buffer? {
            guard CVPixelBufferGetPlaneCount(frame) == (plane == nil ? 0 : 2) else { return nil }
            let width = plane.map { CVPixelBufferGetWidthOfPlane(frame, $0) } ?? CVPixelBufferGetWidth(frame)
            let height = plane.map { CVPixelBufferGetHeightOfPlane(frame, $0) } ?? CVPixelBufferGetHeight(frame)
            let stride = plane.map { CVPixelBufferGetBytesPerRowOfPlane(frame, $0) } ?? CVPixelBufferGetBytesPerRow(frame)
            let address = plane.map { CVPixelBufferGetBaseAddressOfPlane(frame, $0) } ?? CVPixelBufferGetBaseAddress(frame)
            let channels = plane == 1 ? 2 : 1
            guard let address, width > 0, height > 0, width <= stride / bytes / channels, stride <= CVPixelBufferGetDataSize(frame) / height else { return nil }
            return vImage_Buffer(data: address, height: vImagePixelCount(height), width: vImagePixelCount(width * channels), rowBytes: stride)
        }
        guard var from = view(input), var to = view(output), from.width == to.width, from.height == to.height else { return false }
        return apply(&from, &to) == kvImageNoError
    }
}
