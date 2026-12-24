import Foundation
#if canImport(MacPixels)
import BoundedMemory
import MacPixels
import PlatformRasterMac
#endif
import DocumentMessages
import DocumentRecords
import PlatformServices

public enum DocumentReceivedPDFWire {
    public static let colorSpaces: [PlatformColorSpace] = {
        var names = ["kCGColorSpaceLinearSRGB", "kCGColorSpaceExtendedSRGB", "kCGColorSpaceExtendedLinearSRGB", "kCGColorSpaceDisplayP3"]
        if #available(macOS 10.14.3, *) { names.append("kCGColorSpaceExtendedLinearDisplayP3") }
        return [.deviceRGB, .sRGB] + names.map(PlatformColorSpace.named)
    }()

    public static var colorSpaceCount: Int { colorSpaces.count }

    private static func page(_ frame: DocumentRasterFrame, raster: PlatformImage?) -> DocumentPDFPage? {
        DocumentPDFPage(imageSize: frame.metadata.imageSize, raster: raster, pageCount: frame.metadata.pageCount)
    }
}

#if canImport(MacPixels)
extension DocumentReceivedPDFWire {
    #if DEBUG
    static var testDidClearPixels: ((Int) -> Void)?
    #endif

    static func prewarmDisplayProfile() {
        _ = MacDisplayProfile.current(useCached: true)
    }

    public static func encodeSurface(metadata: Data, width: Int, height: Int, pixelBits: Int, info: UInt32, sourceRow: Int, pixels: NSData) -> (metadata: Data, surface: DocumentSurface)? {
        let pixelBytes = pixelBits / 8
        let row = SurfaceBytes.alignedRow(bytes: width * pixelBytes)
        let format = DocumentSurfaceLayout.format(pixelBits: pixelBits, info: info)
        guard row <= DocumentLimits.maximumPixelBytes / height,
              let surface = SurfaceBytes.make(width: width, height: height, bytesPerElement: pixelBytes, bytesPerRow: row, pixelFormat: format),
              DocumentLimits.surfaceLayout(surface).isValid(width: width, height: height, pixelBytes: pixelBytes, format: format) else { return nil }
        guard initializePixels(source: pixels, sourceRow: sourceRow, surface: surface, activeRow: width * pixelBytes) else { return nil }
        return (metadata, surface)
    }

    public static func initializePixels(source: NSData, offset: Int = 0, sourceRow: Int, surface: DocumentSurface, activeRow: Int) -> Bool {
        guard surface.planeCount == 0, surface.allocationSize > 0, surface.allocationSize <= DocumentLimits.maximumPixelBytes else { return false }
        return initializePixels(source: source, offset: offset, sourceRow: sourceRow, target: .surface(surface), targetRow: surface.bytesPerRow, activeRow: activeRow, height: surface.height)
    }

    enum PixelTarget {
        case surface(DocumentSurface)
        case region(DocumentSurface, Range<Int>)
    }

    static func initializePixels(source: NSData, offset: Int = 0, sourceRow: Int, target: PixelTarget, targetRow: Int, activeRow: Int, height: Int) -> Bool {
        let surface: DocumentSurface, region: Range<Int>
        switch target {
        case let .surface(value):
            surface = value
            region = 0 ..< value.allocationSize
        case let .region(value, range):
            guard range.lowerBound >= 0, range.upperBound <= value.allocationSize else { return false }
            surface = value
            region = range
        }
        let allocationSize = region.count
        guard height > 0, height <= 8192, activeRow > 0, activeRow <= sourceRow, activeRow <= targetRow,
              offset >= 0, offset <= source.length, sourceRow <= (source.length - offset) / height,
              targetRow <= allocationSize / height, allocationSize <= DocumentLimits.maximumPixelBytes else { return false }
        let count = targetRow * height
        let copied = if sourceRow == activeRow && targetRow == activeRow {
            SurfaceBytes.write(source: source, offset: offset, to: surface, at: region.lowerBound, count: count)
        } else {
            SurfaceBytes.writeRows(source: source, offset: offset, sourceRow: sourceRow, activeRow: activeRow, height: height, to: surface, at: region.lowerBound, targetRow: targetRow)
        }
        guard copied else { return false }
        if allocationSize > count, !SurfaceBytes.zero(surface, offset: region.lowerBound + count, count: allocationSize - count) { return false }
        #if DEBUG
        testDidClearPixels?((targetRow - activeRow) * height + allocationSize - count)
        #endif
        return true
    }

    private static func layout(_ frame: DocumentRasterFrame, row: Int) -> PlatformPixelLayout? {
        let space = frame.color < colorSpaces.count ? colorSpaces[frame.color] : MacDisplayProfile.current(fingerprint: frame.profile).flatMap { $0.fingerprint == frame.profile ? $0.colorSpace : nil }
        return space.map { PlatformPixelLayout(width: frame.width, height: frame.height, bytesPerRow: row, format: frame.bits == 16 ? .rgba16Float : frame.info == 0x2002 ? .bgra8 : .rgba8, colorSpace: $0) }
    }

    public static func decode(metadata data: Data, surface: DocumentSurface) -> DocumentPDFPage? {
        guard let (frame, row) = surfaceFrame(data, surface: surface) else { return nil }
        return page(frame, raster: layout(frame, row: row).flatMap { PlatformImage(surface: surface, layout: $0) })
    }

    static func accepts(metadata: Data, surface: DocumentSurface) -> Bool { surfaceFrame(metadata, surface: surface) != nil }

    private static func surfaceFrame(_ data: Data, surface: DocumentSurface) -> (frame: DocumentRasterFrame, row: Int)? {
        guard let frame = DocumentLimits.surfaceLayout(surface).rasterFrame(data, colorSpaces: colorSpaceCount) else { return nil }
        return (frame, surface.bytesPerRow)
    }
}
#else
extension DocumentReceivedPDFWire {
    static func prewarmDisplayProfile() {}

    private static func frame(_ metadata: Data, _ surface: DocumentSurface) -> DocumentRasterFrame? {
        guard let frame = DocumentLimits.surfaceLayout(surface).rasterFrame(metadata, colorSpaces: colorSpaceCount), frame.pixelBits == 32, frame.color < colorSpaceCount else { return nil }
        return frame
    }

    static func accepts(metadata: Data, surface: DocumentSurface) -> Bool { frame(metadata, surface) != nil }

    public static func decode(metadata: Data, surface: DocumentSurface) -> DocumentPDFPage? {
        frame(metadata, surface).flatMap { page($0, raster: surface.image(colorSpace: colorSpaces[$0.color])) }
    }
}
#endif
