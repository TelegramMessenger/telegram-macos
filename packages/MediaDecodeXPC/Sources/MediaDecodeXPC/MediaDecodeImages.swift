import Foundation
import VideoToolbox
import BoundedMemory
import MediaDecodeTransport
import PlatformServices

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
    private static let renderer = Platform.current.pictures.renderer(managesColor: true, keepsIntermediates: false)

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
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              MediaDecodeLimits.validPlane(width: width, height: height, bytesPerRow: row, bytesPerElement: 4, offset: 0, allocationSize: CVPixelBufferGetDataSize(buffer)),
              let provider = MDPixelBufferCreateDataProvider(buffer, row * height) else { return nil }
        var colorSpace = CGColorSpaceCreateDeviceRGB()
        if let value = CVBufferGetAttachment(buffer, kCVImageBufferCGColorSpaceKey, nil)?.takeUnretainedValue(), CFGetTypeID(value) == CGColorSpace.typeID {
            colorSpace = value as! CGColorSpace
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    public static func firstFrameGeometry(size: CGSize, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize) -> (CGAffineTransform, CGSize)? {
        guard aspect.isFinite, aspect > 0 else { return nil }
        let display = CGAffineTransform(scaleX: aspect, y: 1).concatenating(CGAffineTransform(a: transform.a, b: -transform.b, c: -transform.c, d: transform.d, tx: transform.tx, ty: -transform.ty))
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
        let ownsDecoded: Bool
        if CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA {
            guard let image = thumbnailImage(buffer) else { return nil }
            decoded = image
            ownsDecoded = false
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
            ownsDecoded = true
        }
        if ownsDecoded, imageTransform.isIdentity,
           decoded.width == Int(outputSize.width),
           decoded.height == Int(outputSize.height),
           Int(sourceSize.width) == decoded.width,
           Int(sourceSize.height) == decoded.height {
            return decoded
        }
        let outputWidth = Int(outputSize.width)
        let outputHeight = Int(outputSize.height)
        let bytesPerRow = outputWidth * 4
        let colorSpace = decoded.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let pixels = HeapBytes.render(width: outputWidth, height: outputHeight, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo, limit: MediaDecodeLimits.maximumSurfaceBytes, draw: { target in
            target.interpolationQuality = .low
            target.concatenate(imageTransform)
            target.draw(decoded, in: CGRect(origin: .zero, size: sourceSize))
            return true
        }), let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: outputWidth, height: outputHeight, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func resampledYUV(_ buffer: CVPixelBuffer, width: Int, height: Int, rotated: Bool) -> CVPixelBuffer? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetPlaneCount(buffer) == 2 else { return nil }
        let sourceWidth = CVPixelBufferGetWidth(buffer), sourceHeight = CVPixelBufferGetHeight(buffer)
        let chromaWidth = CVPixelBufferGetWidthOfPlane(buffer, 1), chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        guard CVPixelBufferGetWidthOfPlane(buffer, 0) == sourceWidth, CVPixelBufferGetHeightOfPlane(buffer, 0) == sourceHeight,
              chromaWidth == (sourceWidth + 1) / 2, chromaHeight == (sourceHeight + 1) / 2 else { return nil }
        let horizontalChroma = CVBufferGetAttachment(buffer, "org.telegram.MediaDecode.thumbnailChroma422" as CFString, nil)?.takeUnretainedValue() as? Bool == true
        let unscaled = width == sourceWidth && height == sourceHeight
        let shift: Float = (rotated || unscaled) && !horizontalChroma ? 0 : 0.25
        var output: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_4444AYpCbCr8, nil, &output) == kCVReturnSuccess, let output,
              MDPixelBufferResampleYUV(buffer, output, shift, horizontalChroma, MediaDecodeLimits.maximumSurfaceBytes) else { return nil }
        if let attachments = CVBufferGetAttachments(buffer, .shouldPropagate) { CVBufferSetAttachments(output, attachments, .shouldPropagate) }
        return output
    }

    public static func preparedImage(_ source: PlatformPicture, transform: AffineTransform, aspect: Double, maximumSize: CGSize, allowUpscaling: Bool = false) -> PlatformPicture? {
        var image = source.transformed(by: AffineTransform(scaleByX: CGFloat(aspect), byY: 1)).transformed(by: transform)
        let extent = image.extent
        guard !extent.isInfinite, !extent.isNull, extent.width > 0, extent.height > 0 else { return nil }
        image = image.transformed(by: AffineTransform(translationByX: -extent.minX, byY: -extent.minY))
        let scale = min(allowUpscaling ? CGFloat.greatestFiniteMagnitude : 1, maximumSize.width / extent.width, maximumSize.height / extent.height)
        guard scale.isFinite, scale > 0 else { return nil }
        return image.transformed(by: AffineTransform(scale: scale))
    }

    public static func preparedImage(_ source: PlatformPicture, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool = false) -> PlatformPicture? {
        let shown = info.displayTransform
        return preparedImage(source, transform: AffineTransform(m11: shown.a, m12: shown.b, m21: shown.c, m22: shown.d, tX: shown.tx, tY: shown.ty), aspect: info.sampleAspectRatio, maximumSize: maximumSize, allowUpscaling: allowUpscaling)
    }

    public static func image(_ frame: MediaDecodeVideoFrame, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool = false) -> PlatformImage? {
        guard let source = sourceImage(frame.pixelBuffer), let image = preparedImage(source, info: info, maximumSize: maximumSize, allowUpscaling: allowUpscaling) else { return nil }
        return renderer.image(image, in: image.extent)
    }

    private static func sourceImage(_ buffer: CVPixelBuffer) -> PlatformPicture? {
        guard CVPixelBufferGetPixelFormatType(buffer) == MediaDecodePixels.alphaPlanarFormat else { return Platform.current.pictures.picture(ofNative: buffer) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = width * 4
        guard let pixels = MediaDecodePixels.webm(buffer, width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: false),
              let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return Platform.current.pictures.picture(ofNative: image)
    }
}
