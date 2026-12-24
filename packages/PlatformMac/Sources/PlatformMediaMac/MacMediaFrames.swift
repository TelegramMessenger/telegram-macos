import BoundedMemory
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import IOSurface
import PlatformMediaNative

public typealias MacMediaPixelBuffer = CVPixelBuffer
public typealias MacMediaSampleBuffer = CMSampleBuffer
public typealias MacMediaSurface = IOSurface
public typealias MacMediaColorSpace = CGColorSpace
public typealias MacMediaImage = CGImage

public enum MacMediaFrames {
    public static let maximumSide = 8192
    public static let maximumPixels = 4096 * 4096
    public static let maximumSurfaceBytes = 128 * 1024 * 1024
    public static let maximumPictureSide = 2048

    public static func validDimensions(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maximumSide && height <= maximumSide && width <= maximumPixels / height
    }

    public static func validPlane(width: Int, height: Int, bytesPerRow: Int, bytesPerElement: Int, offset: Int, allocationSize: Int) -> Bool {
        guard width > 0, width <= maximumSide, height > 0, height <= maximumSide,
              bytesPerElement > 0, bytesPerElement <= 4, bytesPerRow > 0,
              allocationSize > 0, allocationSize <= maximumSurfaceBytes, offset >= 0, offset < allocationSize else { return false }
        let minimumRow = width.multipliedReportingOverflow(by: bytesPerElement)
        let length = bytesPerRow.multipliedReportingOverflow(by: height)
        return !minimumRow.overflow && !length.overflow && bytesPerRow >= minimumRow.partialValue && length.partialValue <= allocationSize - offset
    }

    public static func pixelBuffer(_ surface: MacMediaSurface) -> MacMediaPixelBuffer? {
        guard validDimensions(width: surface.width, height: surface.height), surface.allocationSize > 0, surface.allocationSize <= maximumSurfaceBytes else { return nil }
        switch surface.pixelFormat {
        case kCVPixelFormatType_32BGRA:
            guard surface.planeCount == 0, surface.bytesPerElement == 4, surface.elementWidth == 1, surface.elementHeight == 1,
                  validPlane(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, bytesPerElement: 4, offset: 0, allocationSize: surface.allocationSize) else { return nil }
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, 0x76306138, 0x78343230, 0x78663230:
            let alpha = surface.pixelFormat == 0x76306138
            let elementBytes = surface.pixelFormat == 0x78343230 || surface.pixelFormat == 0x78663230 ? 2 : 1
            guard surface.planeCount == (alpha ? 3 : 2) else { return nil }
            var ranges: [Range<Int>] = []
            for index in 0 ..< surface.planeCount {
                let chroma = index == 1
                let planeWidth = surface.widthOfPlane(at: index)
                let planeHeight = surface.heightOfPlane(at: index)
                let bytesPerRow = surface.bytesPerRowOfPlane(at: index)
                let bytesPerElement = surface.bytesPerElementOfPlane(at: index)
                guard surface.elementWidthOfPlane(at: index) == 1, surface.elementHeightOfPlane(at: index) == 1,
                      let offset = Int(exactly: PMNSurfacePlaneOffset(surface, index)),
                      planeWidth == (chroma ? (surface.width + 1) / 2 : surface.width),
                      planeHeight == (chroma ? (surface.height + 1) / 2 : surface.height),
                      bytesPerElement == (chroma ? elementBytes * 2 : elementBytes),
                      validPlane(width: planeWidth, height: planeHeight, bytesPerRow: bytesPerRow, bytesPerElement: bytesPerElement, offset: offset, allocationSize: surface.allocationSize) else { return nil }
                let range = offset ..< offset + bytesPerRow * planeHeight
                guard ranges.allSatisfy({ !$0.overlaps(range) }) else { return nil }
                ranges.append(range)
            }
        default:
            return nil
        }
        IOSurfaceRemoveAllValues(surface)
        return SurfaceBytes.pixelBuffer(surface)
    }

    public static func attachLease(_ lease: AnyObject, to buffer: MacMediaPixelBuffer) {
        CVBufferSetAttachment(buffer, "org.telegram.MediaDecode.lease" as CFString, lease, .shouldNotPropagate)
    }

    public static func videoBuffer(_ surface: MacMediaSurface, matrix: Int64, primaries: Int64, transfer: Int64, chromaLeft: Bool, lease: @autoclosure () -> AnyObject) -> MacMediaPixelBuffer? {
        guard let buffer = pixelBuffer(surface),
              MacMediaVideoColor.attach(matrix: matrix, primaries: primaries, transfer: transfer, chromaLeft: chromaLeft, to: buffer) else { return nil }
        attachLease(lease(), to: buffer)
        return buffer
    }

    public static func pictureBuffer(_ surface: MacMediaSurface, colorSpace: Int64, sourceSize: CGSize, maximumSize: CGSize) -> MacMediaPixelBuffer? {
        guard surface.width <= Int(maximumSize.width), surface.height <= Int(maximumSize.height), surface.pixelFormat == kCVPixelFormatType_32BGRA,
              let buffer = pixelBuffer(surface), let colorSpace = MacMediaImages.thumbnailColorSpace(colorSpace) else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
        CVBufferSetAttachment(buffer, "org.telegram.MediaDecode.sourceSize" as CFString, [Double(sourceSize.width), Double(sourceSize.height)] as CFArray, .shouldPropagate)
        return buffer
    }

    public static func surfaceID(of buffer: MacMediaPixelBuffer) -> UInt32? {
        CVPixelBufferGetIOSurface(buffer).map { IOSurfaceGetID($0.takeUnretainedValue()) }
    }

    public static func surfaceInfo(of buffer: MacMediaPixelBuffer) -> (surface: MacMediaSurface, id: UInt32, allocSize: Int)? {
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { return nil }
        return (surface, IOSurfaceGetID(surface), IOSurfaceGetAllocSize(surface))
    }

    public static func surfaceID(of surface: MacMediaSurface) -> UInt32 {
        IOSurfaceGetID(surface)
    }

    public static func allocSize(of surface: MacMediaSurface) -> Int {
        IOSurfaceGetAllocSize(surface)
    }

    public static func pixelBufferSize(of buffer: MacMediaPixelBuffer) -> (width: Int, height: Int) {
        (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer))
    }

    public static func planeOffset(of surface: MacMediaSurface, plane: Int) -> Int64 {
        PMNSurfacePlaneOffset(surface, plane)
    }
}
