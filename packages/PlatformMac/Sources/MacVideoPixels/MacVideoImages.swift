import BoundedMemory
import Foundation
import CoreImage
import MacPixels
import MacVideoNative
import PlatformRasterMac
import PlatformServices

public enum MacVideoColor {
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
        return MacVideoImages.videoColorSpace(primaries: index, transfer: displayTransferIndex)
    }

    public static func attach(matrix: Int64, primaries: Int64, transfer: Int64, chromaLeft: Bool = false, to buffer: CVPixelBuffer) -> Bool {
        guard (0 ... 3).contains(matrix), (0 ... 3).contains(primaries), (0 ... 4).contains(transfer) else { return false }
        let primaryIndex = primaries > 0 ? Int(primaries) - 1 : 0
        let transferIndex = transfer == 3 || transfer == 4 ? Int(transfer) - 1 : displayTransferIndex
        guard let space = MacVideoImages.videoColorSpace(primaries: primaryIndex, transfer: transferIndex) else { return false }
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

    public static func displayColorSpace(attachments: CFDictionary?) -> CGColorSpace? {
        let values = attachments as? [String: Any] ?? [:]
        let transfer = values[kCVImageBufferTransferFunctionKey as String] as? String
        guard !isHighDynamicRange(transfer: transfer.map { $0 as CFString }) else { return nil }
        return displayColorSpace(primaries: (values[kCVImageBufferColorPrimariesKey as String] as? String).map { $0 as CFString })
    }

    public static func displayColorSpace(replacing colorSpace: CGColorSpace) -> CGColorSpace {
        guard let index = MacVideoImages.videoColorSpaceIndex(colorSpace), index.transfer == 0 else { return colorSpace }
        return MacVideoImages.videoColorSpace(primaries: index.primaries, transfer: displayTransferIndex) ?? colorSpace
    }
}

public enum MacVideoImages {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    private static let thumbnailColorSpaces: [CFString] = [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.itur_709, CGColorSpace.extendedSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.linearSRGB, CGColorSpace.itur_2020, CGColorSpace.genericRGBLinear]

    private static let videoColorSpaces: [CGColorSpace?] = {
        let matrices = [kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVImageBufferYCbCrMatrix_ITU_R_2020]
        return zip(MacVideoColor.primaries, matrices).flatMap { primary, matrix in
            MacVideoColor.transfers.map { transfer in
                CVImageBufferCreateColorSpaceFromAttachments([kCVImageBufferColorPrimariesKey: primary, kCVImageBufferTransferFunctionKey: transfer, kCVImageBufferYCbCrMatrixKey: matrix] as CFDictionary)?.takeRetainedValue()
            }
        }
    }()

    static func videoColorSpace(primaries: Int, transfer: Int) -> CGColorSpace? {
        let count = MacVideoColor.transfers.count
        guard (0 ..< MacVideoColor.primaries.count).contains(primaries), (0 ..< count).contains(transfer) else { return nil }
        return videoColorSpaces[primaries * count + transfer]
    }

    static func videoColorSpaceIndex(_ colorSpace: CGColorSpace) -> (primaries: Int, transfer: Int)? {
        guard let index = videoColorSpaces.firstIndex(where: { $0.map { CFEqual($0, colorSpace) } ?? false }) else { return nil }
        let count = MacVideoColor.transfers.count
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

    public static func thumbnailOutputColorSpace(_ source: CGColorSpace?) -> CGColorSpace {
        if let source, thumbnailColorSpaceID(source) != nil { return source }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    public static func thumbnailSurface(_ image: PlatformImage) -> (surface: MacVideoPixels.Surface, colorSpaceID: Int64)? {
        guard let cgImage = image.cgImage, cgImage.width > 0, cgImage.height > 0, cgImage.width <= 2048, cgImage.height <= 2048 else { return nil }
        let outputSpace = thumbnailOutputColorSpace(cgImage.colorSpace)
        guard let colorSpaceID = thumbnailColorSpaceID(outputSpace) else { return nil }
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        guard CVPixelBufferCreate(nil, cgImage.width, cgImage.height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
              let context = SurfaceBytes.context(surface, width: cgImage.width, height: cgImage.height, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: outputSpace, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        return (surface, colorSpaceID)
    }

    public static func firstFrameImage(buffer: MacVideoPixels.FrameBuffer, sourceSize: CGSize, outputSize: CGSize, transform: CGAffineTransform,
                                       isBGRA: Bool, resampleRotated: Bool?, makeTransfer: () -> PlatformVideoTransfer?) -> PlatformImage? {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let decoded: CGImage
        if isBGRA {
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
                  let colorSpace = MacVideoColor.displayColorSpace(attachments: attachments) ?? CVImageBufferCreateColorSpaceFromAttachments(attachments)?.takeRetainedValue() else { return nil }
            var transferSource = buffer
            if let rotated = resampleRotated {
                guard let sampled = resampledYUV(buffer, width: width, height: height, rotated: rotated) else { return nil }
                transferSource = sampled
            }
            var rgb: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, Int(sourceSize.width), Int(sourceSize.height), kCVPixelFormatType_32BGRA, nil, &rgb) == kCVReturnSuccess, let rgb,
                  let transfer = makeTransfer(), transfer(transferSource, rgb) else { return nil }
            CVBufferSetAttachment(rgb, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
            guard let image = thumbnailImage(rgb) else { return nil }
            decoded = image
        }
        if !isBGRA, transform.isIdentity,
           decoded.width == Int(outputSize.width),
           decoded.height == Int(outputSize.height),
           Int(sourceSize.width) == decoded.width,
           Int(sourceSize.height) == decoded.height {
            return PlatformImage(decoded)
        }
        let colorSpace = decoded.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        return MacRaster.image(width: Int(outputSize.width), height: Int(outputSize.height), space: colorSpace, .bgra) { target in
            target.interpolationQuality = .low
            target.concatenate(transform)
            target.draw(decoded, in: CGRect(origin: .zero, size: sourceSize))
        }.map { PlatformImage($0) }
    }

    public static func thumbnailImage(_ buffer: CVPixelBuffer) -> CGImage? {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              MacVideoPixels.fits(width: width, height: height, bytesPerRow: row, size: CVPixelBufferGetDataSize(buffer)),
              let provider = MVPixelBufferCreateDataProvider(buffer, row * height) else { return nil }
        var colorSpace = CGColorSpaceCreateDeviceRGB()
        if let value = CVBufferGetAttachment(buffer, kCVImageBufferCGColorSpaceKey, nil)?.takeUnretainedValue(), CFGetTypeID(value) == CGColorSpace.typeID {
            colorSpace = value as! CGColorSpace
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    public static func resampledYUV(_ buffer: CVPixelBuffer, width: Int, height: Int, rotated: Bool) -> CVPixelBuffer? {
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
              MVPixelBufferResampleYUV(buffer, output, shift, horizontalChroma, MacVideoPixels.maximumBytes) else { return nil }
        if let attachments = CVBufferGetAttachments(buffer, .shouldPropagate) { CVBufferSetAttachments(output, attachments, .shouldPropagate) }
        return output
    }

    public static func preparedImage(_ source: CIImage, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize, allowUpscaling: Bool = false) -> CIImage? {
        var image = source.transformed(by: CGAffineTransform(scaleX: aspect, y: 1)).transformed(by: transform)
        let extent = image.extent
        guard !extent.isInfinite, !extent.isNull, extent.width > 0, extent.height > 0 else { return nil }
        image = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let scale = min(allowUpscaling ? CGFloat.greatestFiniteMagnitude : 1, maximumSize.width / extent.width, maximumSize.height / extent.height)
        guard scale.isFinite, scale > 0 else { return nil }
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    public static func image(_ buffer: CVPixelBuffer, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize, allowUpscaling: Bool = false) -> CGImage? {
        guard let source = sourceImage(buffer), let image = preparedImage(source, transform: transform, aspect: aspect, maximumSize: maximumSize, allowUpscaling: allowUpscaling) else { return nil }
        return context.createCGImage(image, from: image.extent)
    }

    private static func sourceImage(_ buffer: CVPixelBuffer) -> CIImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == MacVideoPixels.alphaPlanarFormat else { return CIImage(cvPixelBuffer: buffer) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = width * 4
        guard let pixels = MacVideoPixels.webm(buffer, width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: false),
              let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: image)
    }
}
