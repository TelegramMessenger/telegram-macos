import DocumentRecords
import Foundation

public struct DocumentSurfaceLayout {
    public let width: Int
    public let height: Int
    public let pixelBytes: Int
    public let bytesPerRow: Int
    public let allocationSize: Int
    public let planeCount: Int
    public let pixelFormat: UInt32

    public init(width: Int, height: Int, pixelBytes: Int, bytesPerRow: Int, allocationSize: Int, planeCount: Int, pixelFormat: UInt32) {
        self.width = width
        self.height = height
        self.pixelBytes = pixelBytes
        self.bytesPerRow = bytesPerRow
        self.allocationSize = allocationSize
        self.planeCount = planeCount
        self.pixelFormat = pixelFormat
    }

    public var isBitmap: Bool {
        isValid(width: width, height: height, pixelBytes: 4, format: pixelFormat)
    }

    public func rasterFrame(_ header: Data, colorSpaces: Int) -> DocumentRasterFrame? {
        guard let frame = DocumentRasterFrame.header(header, colorSpaces: colorSpaces),
              isValid(width: frame.width, height: frame.height, pixelBytes: frame.pixelBits / 8, format: Self.format(pixelBits: frame.pixelBits, info: frame.info)) else { return nil }
        return frame
    }

    public static func format(pixelBits: Int, info: UInt32) -> UInt32 {
        pixelBits == 64 ? 0x52476841 : bitmapFormat(bgra: info & 0x2000 == 0x2000)
    }

    fileprivate static func bitmapFormat(bgra: Bool) -> UInt32 {
        bgra ? 0x42475241 : 0x52474241
    }

    public func isValid(width expectedWidth: Int, height expectedHeight: Int, pixelBytes expectedPixelBytes: Int, format: UInt32) -> Bool {
        expectedWidth > 0 && expectedWidth <= 8192 && expectedHeight > 0 && expectedHeight <= 8192 && (expectedPixelBytes == 4 || expectedPixelBytes == 8) && width == expectedWidth && height == expectedHeight && pixelBytes == expectedPixelBytes && bytesPerRow >= width * pixelBytes && bytesPerRow <= DocumentLimits.maximumPixelBytes / height && allocationSize >= bytesPerRow * height && allocationSize <= DocumentLimits.maximumPixelBytes && planeCount == 0 && pixelFormat == format
    }

    public func holds(_ subject: DocumentSubject, alignedRow: @autoclosure () -> Int) -> Bool {
        subject.isValid && isValid(width: subject.width, height: subject.height, pixelBytes: 4, format: Self.format(pixelBits: 32, info: 0)) && bytesPerRow <= alignedRow()
    }
}

public struct DocumentInputPlan {
    public enum Alpha {
        case premultipliedFirst, skipFirst, other
    }

    public let pixels: DocumentPixelLayout
    public let bgra: Bool
    public var reservedBytes: Int { pixels.surfaceBytes + pixels.scratchBytes }

    public init(pixels: DocumentPixelLayout, littleEndian32: Bool, alpha: Alpha) {
        self.pixels = pixels
        bgra = littleEndian32 && (alpha == .premultipliedFirst || alpha == .skipFirst)
    }

    public func accepts(_ surface: DocumentSurfaceLayout) -> Bool {
        surface.isValid(width: pixels.width, height: pixels.height, pixelBytes: 4, format: DocumentSurfaceLayout.bitmapFormat(bgra: bgra))
            && surface.bytesPerRow <= pixels.bytesPerRow && surface.allocationSize <= pixels.surfaceBytes
    }
}
