import Foundation
import CoreVideo
import VideoToolbox
import Accelerate
import ColorPalette

public final class ContentFilterVideoFrames {
    private struct Key: Hashable {
        let width: Int
        let height: Int
        let format: OSType
    }

    private let lock = NSLock()
    private var pools: [Key: CVPixelBufferPool] = [:]
    private var order: [Key] = []
    private var transfer: VTPixelTransferSession?
    private var chromaTable: (saturation: Double, table: [UInt8])?

    public init() {}

    deinit {
        if let transfer {
            VTPixelTransferSessionInvalidate(transfer)
        }
    }

    public func filtered(_ source: CVPixelBuffer, filter: ContentFilter) -> CVPixelBuffer? {
        guard !filter.isIdentity else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        let format = CVPixelBufferGetPixelFormatType(source)
        let biplanar = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let wideBiplanar = format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        if (biplanar || wideBiplanar) && filter.tint == nil {
            return scaledChroma(source, format: format, saturation: filter.saturation, wide: wideBiplanar)
        }
        if wideBiplanar || ContentFilterVideoFrames.isHighDynamicRange(source) {
            return nil
        }
        guard let target = makeBuffer(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source), format: kCVPixelFormatType_32BGRA) else {
            return nil
        }
        if format == kCVPixelFormatType_32BGRA {
            guard copyPlanes(from: source, to: target, planes: 0) else {
                return nil
            }
        } else {
            if transfer == nil {
                var session: VTPixelTransferSession?
                VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &session)
                transfer = session
            }
            guard let transfer, VTPixelTransferSessionTransferImage(transfer, from: source, to: target) == noErr else {
                return nil
            }
        }
        guard CVPixelBufferLockBaseAddress(target, []) == kCVReturnSuccess else {
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(target, []) }
        guard let base = CVPixelBufferGetBaseAddress(target) else {
            return nil
        }
        filter.applyBGRA(bytes: base, width: CVPixelBufferGetWidth(target), height: CVPixelBufferGetHeight(target), bytesPerRow: CVPixelBufferGetBytesPerRow(target))
        CVBufferPropagateAttachments(source, target)
        return target
    }

    static func isHighDynamicRange(_ buffer: CVPixelBuffer) -> Bool {
        guard let transfer = CVBufferGetAttachment(buffer, kCVImageBufferTransferFunctionKey, nil)?.takeUnretainedValue() as? String else {
            return false
        }
        return transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String) || transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
    }

    private func scaledChroma(_ source: CVPixelBuffer, format: OSType, saturation: Double, wide: Bool) -> CVPixelBuffer? {
        guard let target = makeBuffer(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source), format: format), copyPlanes(from: source, to: target, planes: 1) else {
            return nil
        }
        guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else {
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(target, []) == kCVReturnSuccess else {
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(target, []) }
        guard let sourceChroma = CVPixelBufferGetBaseAddressOfPlane(source, 1), let targetChroma = CVPixelBufferGetBaseAddressOfPlane(target, 1) else {
            return nil
        }
        let rows = CVPixelBufferGetHeightOfPlane(target, 1)
        let targetStride = CVPixelBufferGetBytesPerRowOfPlane(target, 1)
        if wide && saturation <= 0 {
            var neutral: UInt32 = 0x80008000
            memset_pattern4(targetChroma, &neutral, targetStride * rows)
        } else if wide {
            let samples = CVPixelBufferGetWidthOfPlane(target, 1) * 2
            let sourceStride = CVPixelBufferGetBytesPerRowOfPlane(source, 1)
            for row in 0 ..< rows {
                let input = (sourceChroma + row * sourceStride).assumingMemoryBound(to: UInt16.self)
                let output = (targetChroma + row * targetStride).assumingMemoryBound(to: UInt16.self)
                for index in 0 ..< samples {
                    let centered = (Double(input[index]) - 32768) * max(0, saturation)
                    output[index] = UInt16(max(0, min(65535, (32768 + centered).rounded()))) & 0xFFC0
                }
            }
        } else if saturation <= 0 {
            memset(targetChroma, 0x80, targetStride * rows)
        } else {
            let table = chromaLookup(saturation)
            var input = vImage_Buffer(data: sourceChroma, height: vImagePixelCount(rows), width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(source, 1) * 2), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(source, 1))
            var output = vImage_Buffer(data: targetChroma, height: vImagePixelCount(rows), width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(target, 1) * 2), rowBytes: targetStride)
            guard table.count == 256 else {
                return nil
            }
            _ = vImageTableLookUp_Planar8(&input, &output, table, vImage_Flags(kvImageNoFlags))
        }
        CVBufferPropagateAttachments(source, target)
        return target
    }

    private func chromaLookup(_ saturation: Double) -> [UInt8] {
        if let chromaTable, chromaTable.saturation == saturation {
            return chromaTable.table
        }
        let table = (0 ..< 256).map { value in UInt8(max(0, min(255, (128 + (Double(value) - 128) * saturation).rounded()))) }
        chromaTable = (saturation, table)
        return table
    }

    private func makeBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        let key = Key(width: width, height: height, format: format)
        let pool: CVPixelBufferPool
        if let existing = pools[key] {
            pool = existing
        } else {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            var created: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(kCFAllocatorDefault, [kCVPixelBufferPoolMinimumBufferCountKey as String: 3] as CFDictionary, attributes as CFDictionary, &created) == kCVReturnSuccess, let created else {
                return nil
            }
            pools[key] = created
            order.append(key)
            if order.count > 2 {
                pools[order.removeFirst()] = nil
            }
            pool = created
        }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess else {
            return nil
        }
        return buffer
    }

    private func copyPlanes(from source: CVPixelBuffer, to target: CVPixelBuffer, planes: Int) -> Bool {
        guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else {
            return false
        }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(target, []) == kCVReturnSuccess else {
            return false
        }
        defer { CVPixelBufferUnlockBaseAddress(target, []) }
        if CVPixelBufferIsPlanar(source) {
            guard CVPixelBufferGetPlaneCount(source) >= planes, CVPixelBufferGetPlaneCount(target) >= planes else {
                return false
            }
            for plane in 0 ..< planes {
                guard let from = CVPixelBufferGetBaseAddressOfPlane(source, plane), let to = CVPixelBufferGetBaseAddressOfPlane(target, plane) else {
                    return false
                }
                copyRows(from: from, sourceStride: CVPixelBufferGetBytesPerRowOfPlane(source, plane), to: to, targetStride: CVPixelBufferGetBytesPerRowOfPlane(target, plane), rows: CVPixelBufferGetHeightOfPlane(source, plane))
            }
            return true
        }
        guard let from = CVPixelBufferGetBaseAddress(source), let to = CVPixelBufferGetBaseAddress(target) else {
            return false
        }
        copyRows(from: from, sourceStride: CVPixelBufferGetBytesPerRow(source), to: to, targetStride: CVPixelBufferGetBytesPerRow(target), rows: CVPixelBufferGetHeight(source))
        return true
    }

    private func copyRows(from source: UnsafeRawPointer, sourceStride: Int, to target: UnsafeMutableRawPointer, targetStride: Int, rows: Int) {
        if sourceStride == targetStride {
            memcpy(target, source, sourceStride * rows)
            return
        }
        let length = min(sourceStride, targetStride)
        for row in 0 ..< rows {
            memcpy(target + row * targetStride, source + row * sourceStride, length)
        }
    }
}
