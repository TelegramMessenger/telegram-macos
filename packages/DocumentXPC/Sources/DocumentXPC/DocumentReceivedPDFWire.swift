import IOSurface
import BoundedMemory
import DocumentMessages
import DocumentRecords

public enum DocumentReceivedPDFWire {
    public static let bufferCapacity = 8 * 1024 * 1024

    public static func bufferMetadata(_ metadata: Data, pixelCount: Int, capacity: Int) -> Data? {
        guard capacity > 0, capacity <= bufferCapacity, pixelCount <= capacity, frame(metadata)?.pixelCount == pixelCount else { return nil }
        return DocumentRasterFrame.encodeBuffered(metadata)
    }

    public static func makeBuffer() -> IOSurface? {
        guard let buffer = IOSurface(properties: [.width: 2048, .height: 1024, .bytesPerElement: 4, .bytesPerRow: 8192, .pixelFormat: UInt32(0x42475241)]), validBuffer(buffer), SurfaceBytes.zero(buffer) else { return nil }
        return buffer
    }

    public static func validBuffer(_ buffer: IOSurface) -> Bool {
        buffer.width == 2048 && buffer.height == 1024 && buffer.bytesPerElement == 4 && buffer.bytesPerRow == 8192 && buffer.allocationSize == bufferCapacity && buffer.planeCount == 0
    }

    #if DEBUG
    static var testDidCompactPixels: ((Int) -> Void)?
    static var testDidClearPixels: ((Int) -> Void)?
    static var testDisplayColorSpace: (() -> CGColorSpace)? {
        didSet {
            profileLock.lock()
            cachedDisplayProfile = nil
            profileLock.unlock()
        }
    }
    #endif
    private static let profileLock = NSLock()
    private static var cachedDisplayProfile: (CGColorSpace, Data)?
    private static let colorSpaces: [CGColorSpace] = {
        var names: [CFString] = [CGColorSpace.sRGB, CGColorSpace.linearSRGB, CGColorSpace.extendedSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.displayP3]
        if #available(macOS 10.14.3, *) {
            names.append(CGColorSpace.extendedLinearDisplayP3)
        }
        return [CGColorSpaceCreateDeviceRGB()] + names.compactMap { CGColorSpace(name: $0) }
    }()

    static func prewarmDisplayProfile() {
        _ = colorSpaces
        _ = displayColorSpace(useCached: true)
    }

    private static func displayColorSpace(space expectedSpace: CGColorSpace? = nil, fingerprint: Data? = nil, useCached: Bool = false) -> (CGColorSpace, Data)? {
        profileLock.lock()
        defer { profileLock.unlock() }
        if useCached, let cachedDisplayProfile { return cachedDisplayProfile }
        if let cachedDisplayProfile, cachedDisplayProfile.0 == expectedSpace || cachedDisplayProfile.1 == fingerprint { return cachedDisplayProfile }
        #if DEBUG
        let space = testDisplayColorSpace?() ?? CGDisplayCopyColorSpace(CGMainDisplayID())
        #else
        let space = CGDisplayCopyColorSpace(CGMainDisplayID())
        #endif
        if let cachedDisplayProfile, cachedDisplayProfile.0 == space { return cachedDisplayProfile }
        guard let profile = space.copyICCData() else { return nil }
        guard let fingerprint = HeapBytes.sha256(profile, range: 0 ..< CFDataGetLength(profile)) else { return nil }
        let result = (space, fingerprint)
        cachedDisplayProfile = result
        return result
    }

    public static func encodeSurface(metadata: DocumentPDFMetadata, image: CGImage, reusing: IOSurface? = nil, rejected: () -> Void = {}) -> (metadata: Data, surface: IOSurface)? {
        guard let header = encodeMetadata(metadata: metadata, image: image),
              let source = image.dataProvider?.data, image.bytesPerRow <= CFDataGetLength(source) / image.height else { rejected(); return nil }
        return encodeSurface(metadata: header, width: image.width, height: image.height, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue, sourceRow: image.bytesPerRow, pixels: source as NSData, reusing: reusing)
    }

    public static func encodeSurface(metadata data: Data, pixels: NSData, reusing: IOSurface? = nil) -> (metadata: Data, surface: IOSurface)? {
        guard let frame = frame(data), frame.pixelCount == pixels.length else { return nil }
        return encodeSurface(metadata: data, width: frame.width, height: frame.height, pixelBits: frame.pixelBits, info: frame.info, sourceRow: frame.row, pixels: pixels, reusing: reusing)
    }

    private static func encodeSurface(metadata: Data, width: Int, height: Int, pixelBits: Int, info: UInt32, sourceRow: Int, pixels: NSData, reusing: IOSurface?) -> (metadata: Data, surface: IOSurface)? {
        let pixelBytes = pixelBits / 8
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * pixelBytes)
        let format = DocumentSurfaceLayout.format(pixelBits: pixelBits, info: info)
        let reusable = reusing.flatMap { surface in
            !surface.isInUse && validSurface(surface, width: width, height: height, pixelBytes: pixelBytes, format: format) ? surface : nil
        }
        guard row <= DocumentLimits.maximumPixelBytes / height,
              let surface = reusable ?? IOSurface(properties: [.width: width, .height: height, .bytesPerElement: pixelBytes, .bytesPerRow: row, .pixelFormat: format]),
              validSurface(surface, width: width, height: height, pixelBytes: pixelBytes, format: format) else { return nil }
        guard initializePixels(source: pixels, sourceRow: sourceRow, surface: surface, activeRow: width * pixelBytes) else { return nil }
        return (metadata, surface)
    }

    public static func initializePixels(source: NSData, offset: Int = 0, sourceRow: Int, surface: IOSurface, activeRow: Int) -> Bool {
        guard surface.planeCount == 0, surface.allocationSize > 0, surface.allocationSize <= DocumentLimits.maximumPixelBytes else { return false }
        return initializePixels(source: source, offset: offset, sourceRow: sourceRow, target: .surface(surface), targetRow: surface.bytesPerRow, activeRow: activeRow, height: surface.height)
    }

    enum PixelTarget {
        case surface(IOSurface)
        case region(IOSurface, Range<Int>)
    }

    static func initializePixels(source: NSData, offset: Int = 0, sourceRow: Int, target: PixelTarget, targetRow: Int, activeRow: Int, height: Int) -> Bool {
        let surface: IOSurface, region: Range<Int>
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
        let surfaceRef = surface as IOSurfaceRef
        let count = targetRow * height
        let copied = if sourceRow == activeRow && targetRow == activeRow {
            BMSurfaceWrite(surfaceRef, region.lowerBound, source as CFData, offset, count)
        } else {
            BMSurfaceWriteRows(surfaceRef, region.lowerBound, targetRow, source as CFData, offset, sourceRow, activeRow, height)
        }
        guard copied else { return false }
        if allocationSize > count, !SurfaceBytes.zero(surface, offset: region.lowerBound + count, count: allocationSize - count) { return false }
        #if DEBUG
        testDidClearPixels?((targetRow - activeRow) * height + allocationSize - count)
        #endif
        return true
    }

    private static func frame(_ data: Data) -> DocumentRasterFrame? {
        DocumentRasterFrame.header(data, colorSpaces: colorSpaces.count)
    }

    private static func page(_ frame: DocumentRasterFrame, row: Int? = nil, provider: (Int) -> CGDataProvider?) -> DocumentPDFPage? {
        let space: CGColorSpace
        if frame.color < colorSpaces.count {
            space = colorSpaces[frame.color]
        } else if let display = displayColorSpace(fingerprint: frame.profile), frame.profile == display.1 {
            space = display.0
        } else {
            return nil
        }
        let row = row ?? frame.row
        guard let provider = provider(row * frame.height),
              let image = CGImage(width: frame.width, height: frame.height, bitsPerComponent: frame.bits, bitsPerPixel: frame.pixelBits, bytesPerRow: row, space: space, bitmapInfo: CGBitmapInfo(rawValue: frame.info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: frame.metadata.imageSize, image: image, pageCount: frame.metadata.pageCount)
    }

    private static func hasDisplayProfileMismatch(_ frame: DocumentRasterFrame?) -> Bool {
        guard let frame, frame.color == DocumentRasterFrame.displayColor else { return false }
        return displayColorSpace(fingerprint: frame.profile)?.1 != frame.profile
    }

    public static func decode(metadata data: Data, surface: IOSurface) -> DocumentPDFPage? {
        guard let (frame, row) = surfaceFrame(data, surface: surface) else { return nil }
        return page(frame, row: row) { SurfaceBytes.dataProvider(surface, count: $0, useCount: true) }
    }

    public static func hasDisplayProfileMismatch(metadata data: Data, surface: IOSurface) -> Bool {
        hasDisplayProfileMismatch(surfaceFrame(data, surface: surface)?.frame)
    }

    private static func validSurface(_ surface: IOSurface, width: Int, height: Int, pixelBytes: Int, format: UInt32) -> Bool {
        DocumentSurfaceLayout(width: surface.width, height: surface.height, pixelBytes: surface.bytesPerElement, bytesPerRow: surface.bytesPerRow, allocationSize: surface.allocationSize, planeCount: surface.planeCount, pixelFormat: surface.pixelFormat).isValid(width: width, height: height, pixelBytes: pixelBytes, format: format)
    }

    private static func surfaceFrame(_ data: Data, surface: IOSurface) -> (frame: DocumentRasterFrame, row: Int)? {
        if validBuffer(surface), let frame = DocumentRasterFrame.buffered(data, colorSpaces: colorSpaces.count, capacity: surface.allocationSize) { return (frame, frame.row) }
        guard let frame = frame(data), validSurface(surface, width: frame.width, height: frame.height, pixelBytes: frame.pixelBits / 8, format: DocumentSurfaceLayout.format(pixelBits: frame.pixelBits, info: frame.info)) else { return nil }
        return (frame, surface.bytesPerRow)
    }

    public static func encode(metadata: DocumentPDFMetadata, image: CGImage) -> Data? {
        guard var result = encodeMetadata(metadata: metadata, image: image) else { return nil }
        let row = image.width * image.bitsPerPixel / 8
        guard DocumentPixelBytes.appendRows(of: image, rowBytes: row, to: &result) else { return nil }
        return result
    }

    public static func encodeParts(metadata: DocumentPDFMetadata, image: CGImage) -> (metadata: Data, pixels: NSData)? {
        guard let result = encodeMetadata(metadata: metadata, image: image) else { return nil }
        let row = image.width * image.bitsPerPixel / 8
        guard let source = image.dataProvider?.data, image.bytesPerRow <= CFDataGetLength(source) / image.height else { return nil }
        if image.bytesPerRow == row, CFDataGetLength(source) == row * image.height {
            return (metadata: result, pixels: source as NSData)
        }
        #if DEBUG
        testDidCompactPixels?(row * image.height)
        #endif
        var compact = Data()
        guard DocumentPixelBytes.appendRows(of: image, rowBytes: row, to: &compact) else { return nil }
        return (metadata: result, pixels: compact as NSData)
    }

    private static func encodeMetadata(metadata: DocumentPDFMetadata, image: CGImage) -> Data? {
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

    public static func mappedMetadata(_ metadata: Data, pixels: DocumentMappedData) -> Data? {
        guard frame(metadata)?.pixelCount == pixels.count, DocumentMappedData.isValid(pixels.data, offset: pixels.offset, count: pixels.count) else { return nil }
        return DocumentRasterFrame.encodeMapped(metadata, offset: pixels.offset)
    }

    private static func splitFrame(_ data: Data, pixels: NSData) -> (frame: DocumentRasterFrame, offset: Int)? {
        DocumentRasterFrame.split(data, colorSpaces: colorSpaces.count, pixels: pixels.length, page: Int(getpagesize()))
    }

    public static func decode(metadata data: Data, pixels: NSData) -> DocumentPDFPage? {
        guard let (frame, offset) = splitFrame(data, pixels: pixels) else { return nil }
        return page(frame) { count in (pixels.copy() as? NSData).flatMap { HeapBytes.dataProvider($0, offset: offset, count: count) } }
    }

    public static func hasDisplayProfileMismatch(metadata data: Data, pixels: NSData) -> Bool {
        hasDisplayProfileMismatch(splitFrame(data, pixels: pixels)?.frame)
    }

    static func decode(_ data: Data) -> DocumentPDFPage? {
        guard let frame = DocumentRasterFrame.reply(data, colorSpaces: colorSpaces.count) else { return nil }
        return page(frame) { HeapBytes.dataProvider(data, offset: frame.pixelOffset, count: $0) }
    }

    static func hasDisplayProfileMismatch(_ data: Data) -> Bool {
        hasDisplayProfileMismatch(DocumentRasterFrame.reply(data, colorSpaces: colorSpaces.count))
    }
}
