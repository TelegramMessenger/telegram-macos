import CoreGraphics
import CoreVideo
import Foundation
import PlatformMediaNative
import PlatformRasterMac
import PlatformServices

public enum MacMediaVideoColor {
    static let matrices: [CFString] = [kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_2020]
    static let primaries: [CFString] = [kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferColorPrimaries_SMPTE_C, kCVImageBufferColorPrimaries_ITU_R_2020]
    static let transfers: [CFString] = [kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferTransferFunction_sRGB, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, kCVImageBufferTransferFunction_ITU_R_2100_HLG]
    public static let displayTransferIndex = 1

    static let videoColorSpaces: [CGColorSpace?] = {
        let matrices = [kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVImageBufferYCbCrMatrix_ITU_R_2020]
        return zip(primaries, matrices).flatMap { primary, matrix in
            transfers.map { transfer in
                CVImageBufferCreateColorSpaceFromAttachments([kCVImageBufferColorPrimariesKey: primary, kCVImageBufferTransferFunctionKey: transfer, kCVImageBufferYCbCrMatrixKey: matrix] as CFDictionary)?.takeRetainedValue()
            }
        }
    }()

    public static func videoColorSpace(primaries: Int, transfer: Int) -> MacMediaColorSpace? {
        let count = transfers.count
        guard (0 ..< Self.primaries.count).contains(primaries), (0 ..< count).contains(transfer) else { return nil }
        return videoColorSpaces[primaries * count + transfer]
    }

    public static func videoColorSpaceIndex(_ colorSpace: MacMediaColorSpace) -> (primaries: Int, transfer: Int)? {
        guard let index = videoColorSpaces.firstIndex(where: { $0.map { CFEqual($0, colorSpace) } ?? false }) else { return nil }
        let count = transfers.count
        return (index / count, index % count)
    }

    static func isHighDynamicRange(transfer: CFString?) -> Bool {
        guard let transfer else { return false }
        return CFEqual(transfer, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ) || CFEqual(transfer, kCVImageBufferTransferFunction_ITU_R_2100_HLG)
    }

    static func displayColorSpace(primaries: CFString?) -> MacMediaColorSpace? {
        let index = primaries.flatMap { value in Self.primaries.firstIndex(where: { CFEqual($0, value) }) } ?? 0
        return videoColorSpace(primaries: index, transfer: displayTransferIndex)
    }

    public static func attach(matrix: Int64, primaries: Int64, transfer: Int64, chromaLeft: Bool = false, to buffer: MacMediaPixelBuffer) -> Bool {
        guard (0 ... 3).contains(matrix), (0 ... 3).contains(primaries), (0 ... 4).contains(transfer) else { return false }
        let primaryIndex = primaries > 0 ? Int(primaries) - 1 : 0
        let transferIndex = transfer == 3 || transfer == 4 ? Int(transfer) - 1 : displayTransferIndex
        guard let space = videoColorSpace(primaries: primaryIndex, transfer: transferIndex) else { return false }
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

    static func displayColorSpace(attachments: CFDictionary?) -> MacMediaColorSpace? {
        let values = attachments as? [String: Any] ?? [:]
        let transfer = values[kCVImageBufferTransferFunctionKey as String] as? String
        guard !isHighDynamicRange(transfer: transfer.map { $0 as CFString }) else { return nil }
        return displayColorSpace(primaries: (values[kCVImageBufferColorPrimariesKey as String] as? String).map { $0 as CFString })
    }

    public static func displayColorSpace(replacing colorSpace: MacMediaColorSpace) -> MacMediaColorSpace {
        guard let index = videoColorSpaceIndex(colorSpace), index.transfer == 0 else { return colorSpace }
        return videoColorSpace(primaries: index.primaries, transfer: displayTransferIndex) ?? colorSpace
    }
}

private struct MacMediaFramePlan {
    enum Format { case bgra, videoRangeNV12, other }

    enum Conversion: Equatable {
        case bgra
        case transfer
        case orientedNV12(rotated: Bool, resample: Bool)
    }

    let conversion: Conversion
    let transferSize: CGSize

    init?(width: Int, height: Int, output: CGSize, format: Format, a: Double, b: Double, c: Double, d: Double) {
        guard MacMediaFrames.validDimensions(width: width, height: height),
              a.isFinite, b.isFinite, c.isFinite, d.isFinite, (a != 0 || b != 0 || c != 0 || d != 0),
              output.width.rounded() == output.width, output.height.rounded() == output.height,
              (1 ... CGFloat(MacMediaFrames.maximumPictureSide)).contains(output.width),
              (1 ... CGFloat(MacMediaFrames.maximumPictureSide)).contains(output.height) else { return nil }
        let source = CGSize(width: CGFloat(width), height: CGFloat(height))
        let rotated = a == 0 && d == 0
        if format == .videoRangeNV12 && (rotated || (b == 0 && c == 0)) {
            transferSize = rotated ? CGSize(width: output.height, height: output.width) : output
            conversion = .orientedNV12(rotated: rotated, resample: transferSize.width == source.width && transferSize.height == source.height)
        } else {
            transferSize = source
            conversion = format == .bgra ? .bgra : .transfer
        }
    }

    static func fit(_ bounds: CGSize, within maximum: CGSize) -> (scale: CGFloat, size: CGSize)? {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
              maximum.width.isFinite, maximum.height.isFinite, maximum.width > 0, maximum.height > 0 else { return nil }
        let scale = min(1, maximum.width / bounds.width, maximum.height / bounds.height)
        guard scale > 0 else { return nil }
        var width = max(1, bounds.width.rounded(.towardZero))
        var height = max(1, bounds.height.rounded(.towardZero))
        if scale < 1 {
            if bounds.width / maximum.width >= bounds.height / maximum.height {
                width = max(1, min(bounds.width, maximum.width).rounded(.towardZero))
                height = (width / CGFloat(Float(bounds.width / bounds.height))).rounded(.towardZero)
            } else {
                height = max(1, min(bounds.height, maximum.height).rounded(.towardZero))
                width = (height / CGFloat(Float(bounds.height / bounds.width))).rounded(.towardZero)
            }
        }
        guard width < CGFloat(Int.max), height < CGFloat(Int.max) else { return nil }
        return (scale, CGSize(width: max(1, width), height: max(1, height)))
    }
}

public enum MacMediaImages {
    private static let thumbnailColorSpaces: [CFString] = [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.itur_709, CGColorSpace.extendedSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.linearSRGB, CGColorSpace.itur_2020, CGColorSpace.genericRGBLinear]

    public static func validatedSourceSize(_ size: CGSize) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width <= 131072, size.height <= 131072 else { return nil }
        return size
    }

    public static func thumbnailColorSpaceID(_ colorSpace: MacMediaColorSpace) -> Int64? {
        if CFEqual(colorSpace, CGColorSpaceCreateDeviceRGB()) { return 0 }
        if let index = MacMediaVideoColor.videoColorSpaces.firstIndex(where: { $0.map { CFEqual($0, colorSpace) } ?? false }) { return Int64(100 + index) }
        guard let name = colorSpace.name, let index = thumbnailColorSpaces.firstIndex(of: name) else { return nil }
        return Int64(index + 1)
    }

    public static func thumbnailColorSpace(_ identifier: Int64) -> MacMediaColorSpace? {
        if identifier == 0 { return CGColorSpaceCreateDeviceRGB() }
        if identifier >= 100, identifier < 100 + MacMediaVideoColor.videoColorSpaces.count { return MacMediaVideoColor.videoColorSpaces[Int(identifier - 100)] }
        guard identifier > 0, identifier <= thumbnailColorSpaces.count else { return nil }
        return CGColorSpace(name: thumbnailColorSpaces[Int(identifier - 1)])
    }

    public static func thumbnailSourceSize(_ buffer: MacMediaPixelBuffer) -> CGSize? {
        guard let value = CVBufferGetAttachment(buffer, "org.telegram.MediaDecode.sourceSize" as CFString, nil)?.takeUnretainedValue() as? [Double],
              value.count == 2 else { return nil }
        return validatedSourceSize(CGSize(width: value[0], height: value[1]))
    }

    public static func thumbnailImage(_ buffer: MacMediaPixelBuffer) -> MacMediaImage? {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              MacMediaFrames.validPlane(width: width, height: height, bytesPerRow: row, bytesPerElement: 4, offset: 0, allocationSize: CVPixelBufferGetDataSize(buffer)),
              let provider = PMNPixelBufferCreateDataProvider(buffer, row * height) else { return nil }
        var colorSpace = CGColorSpaceCreateDeviceRGB()
        if let value = CVBufferGetAttachment(buffer, kCVImageBufferCGColorSpaceKey, nil)?.takeUnretainedValue(), CFGetTypeID(value) == CGColorSpace.typeID {
            colorSpace = value as! CGColorSpace
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    public static func firstFrameGeometry(size: CGSize, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize) -> (CGAffineTransform, CGSize)? {
        guard aspect.isFinite, aspect > 0, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              transform.a.isFinite, transform.b.isFinite, transform.c.isFinite, transform.d.isFinite, transform.tx.isFinite, transform.ty.isFinite else { return nil }
        let display = CGAffineTransform(scaleX: aspect, y: 1).concatenating(CGAffineTransform(a: transform.a, b: -transform.b, c: -transform.c, d: transform.d, tx: transform.tx, ty: -transform.ty))
        guard display.a.isFinite, display.b.isFinite else { return nil }
        let bounds = CGRect(origin: .zero, size: size).applying(display)
        guard !bounds.isInfinite, !bounds.isNull, bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              let (scale, output) = MacMediaFramePlan.fit(bounds.size, within: maximumSize) else { return nil }
        let normalized = display.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
        return (normalized.concatenating(CGAffineTransform(scaleX: scale, y: scale)), output)
    }

    public static func firstFrameImage(_ buffer: MacMediaPixelBuffer, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize,
                                       makeTransfer: () -> PlatformVideoTransfer? = { Platform.current.makeVideoTransfer() }) -> MacMediaImage? {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let format: MacMediaFramePlan.Format
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_32BGRA: format = .bgra
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: format = .videoRangeNV12
        default: format = .other
        }
        guard let (display, outputSize) = firstFrameGeometry(size: CGSize(width: width, height: height), transform: transform, aspect: aspect, maximumSize: maximumSize),
              let plan = MacMediaFramePlan(width: width, height: height, output: outputSize, format: format,
                                           a: transform.a, b: transform.b, c: transform.c, d: transform.d) else { return nil }
        let sourceSize = plan.transferSize
        var imageTransform = display
        let decoded: CGImage
        if plan.conversion == .bgra {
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
                  let colorSpace = MacMediaVideoColor.displayColorSpace(attachments: attachments) ?? CVImageBufferCreateColorSpaceFromAttachments(attachments)?.takeRetainedValue() else { return nil }
            var transferSource = buffer
            if case let .orientedNV12(rotated, resample) = plan.conversion {
                guard let (orientation, _) = firstFrameGeometry(size: sourceSize, transform: transform, aspect: 1, maximumSize: outputSize) else { return nil }
                imageTransform = orientation
                if resample {
                    guard let sampled = resampledYUV(buffer, width: width, height: height, rotated: rotated) else { return nil }
                    transferSource = sampled
                }
            }
            var rgb: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, Int(sourceSize.width), Int(sourceSize.height), kCVPixelFormatType_32BGRA, nil, &rgb) == kCVReturnSuccess, let rgb,
                  let transfer = makeTransfer(), transfer(transferSource, rgb) else { return nil }
            CVBufferSetAttachment(rgb, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
            guard let image = thumbnailImage(rgb) else { return nil }
            decoded = image
        }
        if plan.conversion != .bgra, imageTransform.isIdentity,
           decoded.width == Int(outputSize.width),
           decoded.height == Int(outputSize.height),
           Int(sourceSize.width) == decoded.width,
           Int(sourceSize.height) == decoded.height {
            return decoded
        }
        let colorSpace = decoded.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        return MacRaster.image(width: Int(outputSize.width), height: Int(outputSize.height), space: colorSpace, .bgra) { target in
            target.interpolationQuality = .low
            target.concatenate(imageTransform)
            target.draw(decoded, in: CGRect(origin: .zero, size: sourceSize))
        }
    }

    public static func resampledYUV(_ buffer: MacMediaPixelBuffer, width: Int, height: Int, rotated: Bool) -> MacMediaPixelBuffer? {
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
              PMNPixelBufferResampleYUV(buffer, output, shift, horizontalChroma, MacMediaFrames.maximumSurfaceBytes) else { return nil }
        if let attachments = CVBufferGetAttachments(buffer, .shouldPropagate) { CVBufferSetAttachments(output, attachments, .shouldPropagate) }
        return output
    }

    public static func sourceImage(_ buffer: MacMediaPixelBuffer) -> PlatformPicture? {
        guard CVPixelBufferGetPixelFormatType(buffer) == MacMediaPixels.alphaPlanarFormat else { return Platform.current.pictures.picture(ofNative: buffer) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = width * 4
        guard let pixels = MacMediaPixels.webm(buffer, width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: false),
              let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return Platform.current.pictures.picture(ofNative: image)
    }
}
