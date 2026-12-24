#if canImport(CoreGraphics)
import BoundedMemory
import ContentDigest
import DocumentMessages
import DocumentRecords
import PlatformRasterMac

public enum DocumentReceivedPDFWire {
    #if DEBUG
    static var testDidClearPixels: ((Int) -> Void)?
    static var testDisplayColorSpace: (() -> DocumentColorSpace)? {
        didSet {
            profileLock.lock()
            cachedDisplayProfile = nil
            profileLock.unlock()
        }
    }
    #endif
    private static let profileLock = NSLock()
    private static var cachedDisplayProfile: (DocumentColorSpace, Data)?
    private static let colorSpaces: [DocumentColorSpace] = MacRaster.standardColorSpaces

    static func prewarmDisplayProfile() {
        _ = colorSpaces
        _ = displayColorSpace(useCached: true)
    }

    private static func displayColorSpace(space expectedSpace: DocumentColorSpace? = nil, fingerprint: Data? = nil, useCached: Bool = false) -> (DocumentColorSpace, Data)? {
        profileLock.lock()
        defer { profileLock.unlock() }
        if useCached, let cachedDisplayProfile { return cachedDisplayProfile }
        if let cachedDisplayProfile, cachedDisplayProfile.0 == expectedSpace || cachedDisplayProfile.1 == fingerprint { return cachedDisplayProfile }
        #if DEBUG
        let space = testDisplayColorSpace?() ?? MacRaster.mainDisplayColorSpace()
        #else
        let space = MacRaster.mainDisplayColorSpace()
        #endif
        if let cachedDisplayProfile, cachedDisplayProfile.0 == space { return cachedDisplayProfile }
        guard let profile = space.copyICCData() else { return nil }
        let result = (space, Data(SHA256Digest.hash(profile as Data)))
        cachedDisplayProfile = result
        return result
    }

    public static func encodeSurface(metadata: DocumentPDFMetadata, image: DocumentPixelImage, rejected: () -> Void = {}) -> (metadata: Data, surface: DocumentSurface)? {
        guard let header = encodeMetadata(metadata: metadata, image: image),
              let source = image.dataProvider?.data, image.bytesPerRow <= CFDataGetLength(source) / image.height else { rejected(); return nil }
        return encodeSurface(metadata: header, width: image.width, height: image.height, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue, sourceRow: image.bytesPerRow, pixels: source as NSData)
    }

    private static func encodeSurface(metadata: Data, width: Int, height: Int, pixelBits: Int, info: UInt32, sourceRow: Int, pixels: NSData) -> (metadata: Data, surface: DocumentSurface)? {
        let pixelBytes = pixelBits / 8
        let row = MacRaster.alignedSurfaceRow(bytes: width * pixelBytes)
        let format = DocumentSurfaceLayout.format(pixelBits: pixelBits, info: info)
        guard row <= DocumentLimits.maximumPixelBytes / height,
              let surface = MacRaster.makeSurface(width: width, height: height, bytesPerElement: pixelBytes, bytesPerRow: row, pixelFormat: format),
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
            MacRaster.writeSurface(surface, offset: region.lowerBound, data: source, sourceOffset: offset, count: count)
        } else {
            MacRaster.writeSurfaceRows(surface, offset: region.lowerBound, targetRow: targetRow, data: source, sourceOffset: offset, sourceRow: sourceRow, activeRow: activeRow, height: height)
        }
        guard copied else { return false }
        if allocationSize > count, !SurfaceBytes.zero(surface, offset: region.lowerBound + count, count: allocationSize - count) { return false }
        #if DEBUG
        testDidClearPixels?((targetRow - activeRow) * height + allocationSize - count)
        #endif
        return true
    }

    public static var colorSpaceCount: Int { colorSpaces.count }

    private static func page(_ frame: DocumentRasterFrame, row: Int? = nil, provider: (Int) -> CGDataProvider?) -> DocumentPDFPage? {
        let space: DocumentColorSpace
        if frame.color < colorSpaces.count {
            space = colorSpaces[frame.color]
        } else if let display = displayColorSpace(fingerprint: frame.profile), frame.profile == display.1 {
            space = display.0
        } else {
            return nil
        }
        let row = row ?? frame.row
        guard let provider = provider(row * frame.height),
              let image = MacRaster.makeImage(width: frame.width, height: frame.height, bitsPerComponent: frame.bits, bitsPerPixel: frame.pixelBits, bytesPerRow: row, space: space, bitmapInfo: frame.info, provider: provider) else { return nil }
        return DocumentPDFPage(imageSize: frame.metadata.imageSize, image: image, pageCount: frame.metadata.pageCount)
    }

    public static func decode(metadata data: Data, surface: DocumentSurface) -> DocumentPDFPage? {
        guard let (frame, row) = surfaceFrame(data, surface: surface) else { return nil }
        return page(frame, row: row) { SurfaceBytes.dataProvider(surface, count: $0, useCount: true) }
    }

    static func accepts(metadata: Data, surface: DocumentSurface) -> Bool { surfaceFrame(metadata, surface: surface) != nil }

    private static func surfaceFrame(_ data: Data, surface: DocumentSurface) -> (frame: DocumentRasterFrame, row: Int)? {
        guard let frame = DocumentLimits.surfaceLayout(surface).rasterFrame(data, colorSpaces: colorSpaceCount) else { return nil }
        return (frame, surface.bytesPerRow)
    }

    private static func encodeMetadata(metadata: DocumentPDFMetadata, image: DocumentPixelImage) -> Data? {
        guard metadata.renderedSize == CGSize(width: image.width, height: image.height), image.decode == nil, !image.isMask,
              image.bytesPerRow >= image.width * image.bitsPerPixel / 8,
              DocumentRasterFrame.validFormat(bits: image.bitsPerComponent, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue),
              let space = image.colorSpace else { return nil }
        let color: Int
        let fingerprint: Data
        if let index = colorSpaces.firstIndex(of: space) {
            color = index
            fingerprint = Data()
        } else if let display = displayColorSpace(space: space), display.0 == space {
            color = DocumentRasterFrame.displayColor
            fingerprint = display.1
        } else {
            return nil
        }
        return DocumentRasterFrame.encode(metadata: metadata, bits: image.bitsPerComponent, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue, color: color, profile: fingerprint)
    }
}
#endif
