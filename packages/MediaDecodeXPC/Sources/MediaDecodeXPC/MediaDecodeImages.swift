#if !LOOM_PORTABLE && os(macOS)
import Foundation
import PlatformMediaMac
import PlatformServices

public enum MediaDecodeVideoColor {
    static let displayTransferIndex = MacMediaVideoColor.displayTransferIndex

    public static func attach(matrix: Int64, primaries: Int64, transfer: Int64, chromaLeft: Bool = false, to buffer: MacMediaPixelBuffer) -> Bool {
        MacMediaVideoColor.attach(matrix: matrix, primaries: primaries, transfer: transfer, chromaLeft: chromaLeft, to: buffer)
    }

    public static func displayColorSpace(replacing colorSpace: MacMediaColorSpace) -> MacMediaColorSpace {
        MacMediaVideoColor.displayColorSpace(replacing: colorSpace)
    }
}

public enum MediaDecodeImages {
    private static let renderer = Platform.current.pictures.renderer(managesColor: true, keepsIntermediates: false)

    static func videoColorSpace(primaries: Int, transfer: Int) -> MacMediaColorSpace? {
        MacMediaVideoColor.videoColorSpace(primaries: primaries, transfer: transfer)
    }

    static func videoColorSpaceIndex(_ colorSpace: MacMediaColorSpace) -> (primaries: Int, transfer: Int)? {
        MacMediaVideoColor.videoColorSpaceIndex(colorSpace)
    }

    public static func thumbnailColorSpaceID(_ colorSpace: MacMediaColorSpace) -> Int64? {
        MacMediaImages.thumbnailColorSpaceID(colorSpace)
    }

    public static func thumbnailColorSpace(_ identifier: Int64) -> MacMediaColorSpace? {
        MacMediaImages.thumbnailColorSpace(identifier)
    }

    public static func thumbnailSourceSize(_ buffer: MacMediaPixelBuffer) -> CGSize? {
        MacMediaImages.thumbnailSourceSize(buffer)
    }

    public static func thumbnailImage(_ buffer: MacMediaPixelBuffer) -> MacMediaImage? {
        MacMediaImages.thumbnailImage(buffer)
    }

    public static func firstFrameGeometry(size: CGSize, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize) -> (CGAffineTransform, CGSize)? {
        MacMediaImages.firstFrameGeometry(size: size, transform: transform, aspect: aspect, maximumSize: maximumSize)
    }

    public static func firstFrameImage(_ buffer: MacMediaPixelBuffer, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize,
                                       makeTransfer: () -> PlatformVideoTransfer? = { Platform.current.makeVideoTransfer() }) -> MacMediaImage? {
        MacMediaImages.firstFrameImage(buffer, transform: transform, aspect: aspect, maximumSize: maximumSize, makeTransfer: makeTransfer)
    }

    public static func image(_ frame: MediaDecodeVideoFrame, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool = false) -> PlatformImage? {
        guard let source = MacMediaImages.sourceImage(frame.pixelBuffer), let image = preparedImage(source, info: info, maximumSize: maximumSize, allowUpscaling: allowUpscaling) else { return nil }
        return renderer.image(image, in: image.extent)
    }
}
#endif
