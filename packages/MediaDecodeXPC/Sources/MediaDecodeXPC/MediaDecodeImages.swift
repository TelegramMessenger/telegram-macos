import Foundation
import CoreImage
import CoreGraphics
import CoreVideo
import VideoToolbox

public enum MediaDecodeVideoColor {
    static let matrices: [CFString] = [kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_2020]
    static let primaries: [CFString] = [kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferColorPrimaries_SMPTE_C, kCVImageBufferColorPrimaries_ITU_R_2020]
    static let transfers: [CFString] = [kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferTransferFunction_sRGB, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, kCVImageBufferTransferFunction_ITU_R_2100_HLG]
    static let displayTransferIndex = 1

    static func isHighDynamicRange(transfer: CFString?) -> Bool {
        guard let transfer else { return false }
        return CFEqual(transfer, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ) || CFEqual(transfer, kCVImageBufferTransferFunction_ITU_R_2100_HLG)
    }

    static func displayColorSpace(primaries: CFString?) -> CGColorSpace? {
        let index = primaries.flatMap { value in Self.primaries.firstIndex(where: { CFEqual($0, value) }) } ?? 0
        return MediaDecodeImages.videoColorSpace(primaries: index, transfer: displayTransferIndex)
    }

    public static func attach(matrix: Int64, primaries: Int64, transfer: Int64, chromaLeft: Bool = false, to buffer: CVPixelBuffer) -> Bool {
        guard (0 ... 3).contains(matrix), (0 ... 3).contains(primaries), (0 ... 4).contains(transfer) else { return false }
        let primaryIndex = primaries > 0 ? Int(primaries) - 1 : 0
        let transferIndex = transfer == 3 || transfer == 4 ? Int(transfer) - 1 : displayTransferIndex
        guard let space = MediaDecodeImages.videoColorSpace(primaries: primaryIndex, transfer: transferIndex) else { return false }
        CVBufferRemoveAllAttachments(buffer)
        if matrix > 0 { CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, matrices[Int(matrix) - 1], .shouldPropagate) }
        if primaries > 0 { CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, Self.primaries[primaryIndex], .shouldPropagate) }
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, transfers[transferIndex], .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate)
        if chromaLeft {
            CVBufferSetAttachment(buffer, kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocation_Left, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferChromaLocationBottomFieldKey, kCVImageBufferChromaLocation_Left, .shouldPropagate)
        }
        if CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA, #available(macOS 10.15, *) {
            CVBufferSetAttachment(buffer, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_StraightAlpha, .shouldPropagate)
        }
        return true
    }

    static func displayColorSpace(attachments: CFDictionary?) -> CGColorSpace? {
        let values = attachments as? [String: Any] ?? [:]
        let transfer = values[kCVImageBufferTransferFunctionKey as String] as? String
        guard !isHighDynamicRange(transfer: transfer.map { $0 as CFString }) else { return nil }
        return displayColorSpace(primaries: (values[kCVImageBufferColorPrimariesKey as String] as? String).map { $0 as CFString })
    }

    public static func displayColorSpace(replacing colorSpace: CGColorSpace) -> CGColorSpace {
        guard let index = MediaDecodeImages.videoColorSpaceIndex(colorSpace), index.transfer == 0 else { return colorSpace }
        return MediaDecodeImages.videoColorSpace(primaries: index.primaries, transfer: displayTransferIndex) ?? colorSpace
    }
}

public enum MediaDecodeImages {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    private static let thumbnailColorSpaces: [CFString] = [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.itur_709, CGColorSpace.extendedSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.linearSRGB, CGColorSpace.itur_2020, CGColorSpace.genericRGBLinear]

    private static let videoColorSpaces: [CGColorSpace?] = {
        let matrices = [kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVImageBufferYCbCrMatrix_ITU_R_2020]
        return zip(MediaDecodeVideoColor.primaries, matrices).flatMap { primary, matrix in
            MediaDecodeVideoColor.transfers.map { transfer in
                CVImageBufferCreateColorSpaceFromAttachments([kCVImageBufferColorPrimariesKey: primary, kCVImageBufferTransferFunctionKey: transfer, kCVImageBufferYCbCrMatrixKey: matrix] as CFDictionary)?.takeRetainedValue()
            }
        }
    }()

    static func videoColorSpace(primaries: Int, transfer: Int) -> CGColorSpace? {
        let count = MediaDecodeVideoColor.transfers.count
        guard (0 ..< MediaDecodeVideoColor.primaries.count).contains(primaries), (0 ..< count).contains(transfer) else { return nil }
        return videoColorSpaces[primaries * count + transfer]
    }

    static func videoColorSpaceIndex(_ colorSpace: CGColorSpace) -> (primaries: Int, transfer: Int)? {
        guard let index = videoColorSpaces.firstIndex(where: { $0.map { CFEqual($0, colorSpace) } ?? false }) else { return nil }
        let count = MediaDecodeVideoColor.transfers.count
        return (index / count, index % count)
    }

    public static func thumbnailColorSpaceID(_ colorSpace: CGColorSpace) -> Int64? {
        if CFEqual(colorSpace, CGColorSpaceCreateDeviceRGB()) { return 0 }
        if let index = videoColorSpaces.firstIndex(where: { $0.map { CFEqual($0, colorSpace) } ?? false }) { return Int64(100 + index) }
        guard let name = colorSpace.name, let index = thumbnailColorSpaces.firstIndex(of: name) else { return nil }
        return Int64(index + 1)
    }

    public static func thumbnailColorSpace(_ identifier: Int64) -> CGColorSpace? {
        if identifier == 0 { return CGColorSpaceCreateDeviceRGB() }
        if identifier >= 100, identifier < 100 + videoColorSpaces.count { return videoColorSpaces[Int(identifier - 100)] }
        guard identifier > 0, identifier <= thumbnailColorSpaces.count else { return nil }
        return CGColorSpace(name: thumbnailColorSpaces[Int(identifier - 1)])
    }

    public static func thumbnailSourceSize(_ buffer: CVPixelBuffer) -> CGSize? {
        guard let value = CVBufferGetAttachment(buffer, "org.telegram.MediaDecode.sourceSize" as CFString, nil)?.takeUnretainedValue() as? [Double],
              value.count == 2 else { return nil }
        return validatedSourceSize(CGSize(width: value[0], height: value[1]))
    }

    public static func validatedSourceSize(_ size: CGSize) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width <= 131072, size.height <= 131072 else { return nil }
        return size
    }

    public static func thumbnailImage(_ buffer: CVPixelBuffer) -> CGImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer) else {
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            return nil
        }
        let retained = Unmanaged.passRetained(buffer)
        guard let provider = CGDataProvider(dataInfo: retained.toOpaque(), data: bytes, size: CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer), releaseData: { context, _, _ in
            guard let context else { return }
            let buffer = Unmanaged<CVPixelBuffer>.fromOpaque(context).takeRetainedValue()
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }) else {
            retained.release()
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            return nil
        }
        var colorSpace = CGColorSpaceCreateDeviceRGB()
        if let value = CVBufferGetAttachment(buffer, kCVImageBufferCGColorSpaceKey, nil)?.takeUnretainedValue(), CFGetTypeID(value) == CGColorSpace.typeID {
            colorSpace = unsafeBitCast(value, to: CGColorSpace.self)
        }
        return CGImage(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func imageTransform(for transform: CGAffineTransform) -> CGAffineTransform {
        CGAffineTransform(a: transform.a, b: -transform.b, c: -transform.c, d: transform.d, tx: transform.tx, ty: -transform.ty)
    }

    public static func firstFrameGeometry(size: CGSize, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize) -> (CGAffineTransform, CGSize)? {
        guard aspect.isFinite, aspect > 0 else { return nil }
        let display = CGAffineTransform(scaleX: aspect, y: 1).concatenating(imageTransform(for: transform))
        let bounds = CGRect(origin: .zero, size: size).applying(display)
        guard !bounds.isInfinite, !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(1, Double(maximumSize.width / bounds.width), Double(maximumSize.height / bounds.height))
        guard scale.isFinite, scale > 0 else { return nil }
        let width: Int
        let height: Int
        if scale == 1 {
            width = max(1, Int(bounds.width))
            height = max(1, Int(bounds.height))
        } else if bounds.width / maximumSize.width >= bounds.height / maximumSize.height {
            width = max(1, Int(min(bounds.width, maximumSize.width)))
            height = max(1, Int(Double(width) / Double(Float(bounds.width / bounds.height))))
        } else {
            height = max(1, Int(min(bounds.height, maximumSize.height)))
            width = max(1, Int(Double(height) / Double(Float(bounds.height / bounds.width))))
        }
        let normalized = display.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
        return (normalized.concatenating(CGAffineTransform(scaleX: scale, y: scale)), CGSize(width: width, height: height))
    }

    public static func firstFrameImage(_ buffer: CVPixelBuffer, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize) -> CGImage? {
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        guard let (display, outputSize) = firstFrameGeometry(size: size, transform: transform, aspect: aspect, maximumSize: maximumSize) else { return nil }
        guard outputSize.width <= 2048, outputSize.height <= 2048 else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0, width <= 8192, height <= 8192, width * height <= 16_777_216 else { return nil }
        var sourceSize = size
        var imageTransform = display
        let decoded: CGImage
        if CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA {
            guard let image = thumbnailImage(buffer) else { return nil }
            decoded = image
        } else {
            let defaults: [(CFString, CFString)] = [
                (kCVImageBufferColorPrimariesKey, width >= 1280 || height > 576 ? kCVImageBufferColorPrimaries_ITU_R_709_2 : kCVImageBufferColorPrimaries_SMPTE_C),
                (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
                (kCVImageBufferYCbCrMatrixKey, width >= 1280 || height > 576 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4)
            ]
            for (key, value) in defaults where CVBufferGetAttachment(buffer, key, nil) == nil {
                CVBufferSetAttachment(buffer, key, value, .shouldPropagate)
            }
            guard let attachments = CVBufferGetAttachments(buffer, .shouldPropagate),
                  let colorSpace = MediaDecodeVideoColor.displayColorSpace(attachments: attachments) ?? CVImageBufferCreateColorSpaceFromAttachments(attachments)?.takeRetainedValue() else { return nil }
            var transferSource = buffer
            if CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
               (transform.b == 0 && transform.c == 0) || (transform.a == 0 && transform.d == 0) {
                let rotated = transform.a == 0 && transform.d == 0
                let targetWidth = Int(rotated ? outputSize.height : outputSize.width), targetHeight = Int(rotated ? outputSize.width : outputSize.height)
                guard let (orientation, _) = firstFrameGeometry(size: CGSize(width: targetWidth, height: targetHeight), transform: transform, aspect: 1, maximumSize: outputSize) else { return nil }
                if targetWidth == width && targetHeight == height {
                    guard let sampled = resampledYUV(buffer, width: targetWidth, height: targetHeight, rotated: rotated) else { return nil }
                    transferSource = sampled
                }
                sourceSize = CGSize(width: targetWidth, height: targetHeight)
                imageTransform = orientation
            }
            var rgb: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, Int(sourceSize.width), Int(sourceSize.height), kCVPixelFormatType_32BGRA, nil, &rgb) == kCVReturnSuccess, let rgb else { return nil }
            var transfer: VTPixelTransferSession?
            guard VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer) == noErr, let transfer else { return nil }
            defer { VTPixelTransferSessionInvalidate(transfer) }
            guard VTPixelTransferSessionTransferImage(transfer, from: transferSource, to: rgb) == noErr else { return nil }
            CVBufferSetAttachment(rgb, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
            guard let image = thumbnailImage(rgb) else { return nil }
            decoded = image
        }
        let colorSpace = decoded.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let target = CGContext(data: nil, width: Int(outputSize.width), height: Int(outputSize.height), bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        target.interpolationQuality = .low
        target.concatenate(imageTransform)
        target.draw(decoded, in: CGRect(origin: .zero, size: sourceSize))
        return target.makeImage()
    }

    private struct SamplePosition {
        let lower: Int
        let upper: Int
        let fraction: Float

        init(_ position: Float, limit: Int) {
            let lower = Int(floor(position))
            self.lower = max(0, min(limit - 1, lower))
            self.upper = max(0, min(limit - 1, lower + 1))
            self.fraction = position - Float(lower)
        }
    }

    private static func resampledYUV(_ buffer: CVPixelBuffer, width: Int, height: Int, rotated: Bool) -> CVPixelBuffer? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetPlaneCount(buffer) == 2 else { return nil }
        let sourceWidth = CVPixelBufferGetWidth(buffer), sourceHeight = CVPixelBufferGetHeight(buffer)
        let chromaWidth = CVPixelBufferGetWidthOfPlane(buffer, 1), chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let horizontalChroma = CVBufferGetAttachment(buffer, "org.telegram.MediaDecode.thumbnailChroma422" as CFString, nil)?.takeUnretainedValue() as? Bool == true
        let unscaled = width == sourceWidth && height == sourceHeight
        let shift: Float = (rotated || unscaled) && !horizontalChroma ? 0 : 0.25
        let columns = (0 ..< width).map { column -> (SamplePosition, SamplePosition) in
            let position = (Float(column) + 0.5) * Float(sourceWidth) / Float(width) - 0.5
            return (SamplePosition(position, limit: sourceWidth), SamplePosition(position / 2 - shift, limit: chromaWidth))
        }
        var output: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_4444AYpCbCr8, nil, &output) == kCVReturnSuccess, let output,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferLockBaseAddress(output, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)?.assumingMemoryBound(to: UInt8.self),
              let destination = CVPixelBufferGetBaseAddress(output)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0), chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let destinationStride = CVPixelBufferGetBytesPerRow(output)
        for row in 0 ..< height {
            let position = (Float(row) + 0.5) * Float(sourceHeight) / Float(height) - 0.5
            let y = SamplePosition(position, limit: sourceHeight)
            let uv = SamplePosition(horizontalChroma ? floor(position / 2) : position / 2 - shift, limit: chromaHeight)
            let yTop = luma + y.lower * lumaStride, yBottom = luma + y.upper * lumaStride
            let uvTop = chroma + uv.lower * chromaStride, uvBottom = chroma + uv.upper * chromaStride
            let target = destination + row * destinationStride
            for column in 0 ..< width {
                let (x, cx) = columns[column]
                let top = Float(yTop[x.lower]) * (1 - x.fraction) + Float(yTop[x.upper]) * x.fraction
                let bottom = Float(yBottom[x.lower]) * (1 - x.fraction) + Float(yBottom[x.upper]) * x.fraction
                target[column * 4] = 255
                target[column * 4 + 1] = UInt8(clamping: Int(top * (1 - y.fraction) + bottom * y.fraction + 0.5))
                for component in 0 ..< 2 {
                    let top = Float(uvTop[cx.lower * 2 + component]) * (1 - cx.fraction) + Float(uvTop[cx.upper * 2 + component]) * cx.fraction
                    let bottom = Float(uvBottom[cx.lower * 2 + component]) * (1 - cx.fraction) + Float(uvBottom[cx.upper * 2 + component]) * cx.fraction
                    target[column * 4 + 2 + component] = UInt8(clamping: Int(top * (1 - uv.fraction) + bottom * uv.fraction + 0.5))
                }
            }
        }
        if let attachments = CVBufferGetAttachments(buffer, .shouldPropagate) { CVBufferSetAttachments(output, attachments, .shouldPropagate) }
        return output
    }

    public static func preparedImage(_ source: CIImage, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize, allowUpscaling: Bool = false) -> CIImage? {
        var image = source.transformed(by: CGAffineTransform(scaleX: aspect, y: 1)).transformed(by: imageTransform(for: transform))
        let extent = image.extent
        guard !extent.isInfinite, !extent.isNull, extent.width > 0, extent.height > 0 else { return nil }
        image = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let scale = min(allowUpscaling ? CGFloat.greatestFiniteMagnitude : 1, maximumSize.width / extent.width, maximumSize.height / extent.height)
        guard scale.isFinite, scale > 0 else { return nil }
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    public static func preparedImage(_ source: CIImage, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool = false) -> CIImage? {
        preparedImage(source, transform: info.displayTransform, aspect: info.sampleAspectRatio, maximumSize: maximumSize, allowUpscaling: allowUpscaling)
    }

    public static func image(_ frame: MediaDecodeVideoFrame, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool = false) -> CGImage? {
        guard let source = sourceImage(frame.pixelBuffer), let image = preparedImage(source, info: info, maximumSize: maximumSize, allowUpscaling: allowUpscaling) else { return nil }
        return context.createCGImage(image, from: image.extent)
    }

    private static func sourceImage(_ buffer: CVPixelBuffer) -> CIImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == MediaDecodePixels.alphaPlanarFormat else { return CIImage(cvPixelBuffer: buffer) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = width * 4
        guard let pixels = MediaDecodePixels.webm(buffer, width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: false),
              let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: image)
    }
}
