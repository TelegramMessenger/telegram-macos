import CommonCrypto
import IOSurface
import BoundedMemory
import DocumentRecords

public enum DocumentReceivedPDFWire {
    public static let bufferCapacity = 8 * 1024 * 1024

    private static let bufferMagic = Data([68, 79, 67, 82, 65, 83, 84, 3])

    public static func bufferMetadata(_ metadata: Data, pixelCount: Int, capacity: Int) -> Data? {
        guard capacity > 0, capacity <= bufferCapacity, pixelCount <= capacity, splitFrame(metadata, pixelCount: pixelCount) != nil else { return nil }
        return bufferMagic + metadata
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
    static let magic = Data([68, 79, 67, 82, 65, 83, 84, 1])
    private static let mappedMagic = Data([68, 79, 67, 82, 65, 83, 84, 2])
    private static let headerSize = 28
    private static let profileLock = NSLock()
    private static var cachedDisplayProfile: (CGColorSpace, Data)?
    private static let colorSpaces: [CGColorSpace] = {
        var names: [CFString] = [CGColorSpace.sRGB, CGColorSpace.linearSRGB, CGColorSpace.extendedSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.displayP3]
        if #available(macOS 10.14.3, *) {
            names.append(CGColorSpace.extendedLinearDisplayP3)
        }
        return [CGColorSpaceCreateDeviceRGB()] + names.compactMap { CGColorSpace(name: $0) }
    }()

    private static func validFormat(bits: Int, pixelBits: Int, info: UInt32) -> Bool {
        if bits == 8, pixelBits == 32 {
            return [CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue, CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue, CGImageAlphaInfo.premultipliedLast.rawValue].contains(info)
        }
        return bits == 16 && pixelBits == 64 && info == CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
    }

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
        guard let frame = splitFrame(data, pixelCount: pixels.length) else { return nil }
        let width = Int(frame.metadata.renderedSize.width), height = Int(frame.metadata.renderedSize.height)
        return encodeSurface(metadata: data, width: width, height: height, pixelBits: frame.pixelBits, info: frame.info, sourceRow: frame.row, pixels: pixels, reusing: reusing)
    }

    private static func encodeSurface(metadata: Data, width: Int, height: Int, pixelBits: Int, info: UInt32, sourceRow: Int, pixels: NSData, reusing: IOSurface?) -> (metadata: Data, surface: IOSurface)? {
        let pixelBytes = pixelBits / 8
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * pixelBytes)
        let format = surfaceFormat(pixelBits: pixelBits, info: info)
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

    public static func decode(metadata data: Data, surface: IOSurface) -> DocumentPDFPage? {
        guard let decoded = surfaceReplyFrame(data, surface: surface) else { return nil }
        let frame = decoded.frame, data = decoded.metadata
        let width = Int(frame.metadata.renderedSize.width), height = Int(frame.metadata.renderedSize.height)
        let row = decoded.buffered ? frame.row : surface.bytesPerRow
        let space: CGColorSpace
        if frame.color < colorSpaces.count {
            space = colorSpaces[frame.color]
        } else if let display = displayColorSpace(fingerprint: data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset]), data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset].elementsEqual(display.1) {
            space = display.0
        } else {
            return nil
        }
        guard let provider = SurfaceBytes.dataProvider(surface, count: row * height, useCount: true) else { return nil }
        let metadata = frame.metadata
        guard let image = CGImage(width: width, height: height, bitsPerComponent: frame.bits, bitsPerPixel: frame.pixelBits, bytesPerRow: row, space: space, bitmapInfo: CGBitmapInfo(rawValue: frame.info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: metadata.imageSize, image: image, pageCount: metadata.pageCount)
    }

    public static func hasDisplayProfileMismatch(metadata data: Data, surface: IOSurface) -> Bool {
        guard let decoded = surfaceReplyFrame(data, surface: surface), decoded.frame.color == Int(UInt32.max) else { return false }
        let frame = decoded.frame, data = decoded.metadata
        guard let display = displayColorSpace(fingerprint: data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset]) else { return true }
        return !data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset].elementsEqual(display.1)
    }

    private static func surfaceReplyFrame(_ data: Data, surface: IOSurface) -> (frame: PixelFrame, metadata: Data, buffered: Bool)? {
        if data.starts(with: bufferMagic) {
            guard validBuffer(surface) else { return nil }
            let metadata = Data(data.dropFirst(bufferMagic.count))
            guard let frame = splitFrame(metadata, pixelCount: nil), frame.row * Int(frame.metadata.renderedSize.height) <= surface.allocationSize else { return nil }
            return (frame, metadata, true)
        }
        guard let frame = surfaceFrame(data, surface: surface) else { return nil }
        return (frame, data, false)
    }

    struct SurfaceLayout {
        let width: Int
        let height: Int
        let pixelBytes: Int
        let bytesPerRow: Int
        let allocationSize: Int
        let planeCount: Int
        let pixelFormat: UInt32

        func isValid(width expectedWidth: Int, height expectedHeight: Int, pixelBytes expectedPixelBytes: Int, format: UInt32) -> Bool {
            expectedWidth > 0 && expectedWidth <= 8192 && expectedHeight > 0 && expectedHeight <= 8192 && (expectedPixelBytes == 4 || expectedPixelBytes == 8) && width == expectedWidth && height == expectedHeight && pixelBytes == expectedPixelBytes && bytesPerRow >= width * pixelBytes && bytesPerRow <= DocumentLimits.maximumPixelBytes / height && allocationSize >= bytesPerRow * height && allocationSize <= DocumentLimits.maximumPixelBytes && planeCount == 0 && pixelFormat == format
        }
    }

    private static func validSurface(_ surface: IOSurface, width: Int, height: Int, pixelBytes: Int, format: UInt32) -> Bool {
        SurfaceLayout(width: surface.width, height: surface.height, pixelBytes: surface.bytesPerElement, bytesPerRow: surface.bytesPerRow, allocationSize: surface.allocationSize, planeCount: surface.planeCount, pixelFormat: surface.pixelFormat).isValid(width: width, height: height, pixelBytes: pixelBytes, format: format)
    }

    private static func surfaceFormat(pixelBits: Int, info: UInt32) -> UInt32 {
        pixelBits == 64 ? 0x52476841 : ((info & CGBitmapInfo.byteOrder32Little.rawValue) == CGBitmapInfo.byteOrder32Little.rawValue ? 0x42475241 : 0x52474241)
    }

    private static func surfaceFrame(_ data: Data, surface: IOSurface) -> (metadata: DocumentPDFMetadata, bits: Int, pixelBits: Int, info: UInt32, color: Int, metadataOffset: Int, row: Int)? {
        guard surface.width > 0, surface.width <= 8192, surface.height > 0, surface.height <= 8192,
              surface.bytesPerElement == 4 || surface.bytesPerElement == 8,
              let frame = splitFrame(data, pixelCount: surface.width * surface.height * surface.bytesPerElement) else { return nil }
        let format = surfaceFormat(pixelBits: frame.pixelBits, info: frame.info)
        guard validSurface(surface, width: Int(frame.metadata.renderedSize.width), height: Int(frame.metadata.renderedSize.height), pixelBytes: frame.pixelBits / 8, format: format) else { return nil }
        return frame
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
        guard metadata.isValid, metadata.renderedSize == CGSize(width: image.width, height: image.height), image.decode == nil, !image.isMask,
              validFormat(bits: image.bitsPerComponent, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue),
              let space = image.colorSpace,
              let metadataBytes = DocumentPDFWire.encode(metadata) else { return nil }
        let color: UInt32
        let fingerprint: Data
        if let index = colorSpaces.firstIndex(of: space) {
            color = UInt32(index)
            fingerprint = Data()
        } else if let display = displayColorSpace(space: space), display.0 == space {
            color = UInt32.max
            fingerprint = display.1
        } else {
            return nil
        }
        let row = image.width * image.bitsPerPixel / 8
        guard row <= DocumentLimits.maximumPixelBytes / image.height, image.bytesPerRow >= row else { return nil }
        var writer = DocumentWireWriter(data: magic)
        writer.integer(metadataBytes.count)
        writer.integer(image.bitsPerComponent)
        writer.integer(image.bitsPerPixel)
        writer.integer(Int(image.bitmapInfo.rawValue))
        writer.integer(Int(color))
        writer.data.append(fingerprint)
        writer.data.append(metadataBytes)
        return writer.data
    }

    public static func mappedMetadata(_ metadata: Data, pixels: DocumentMappedData) -> Data? {
        guard splitFrame(metadata, pixelCount: pixels.count) != nil, DocumentMappedData.isValid(pixels.data, offset: pixels.offset, count: pixels.count) else { return nil }
        var writer = DocumentWireWriter(data: mappedMagic)
        writer.integer(pixels.offset)
        writer.data.append(metadata)
        return writer.data
    }

    private typealias PixelFrame = (metadata: DocumentPDFMetadata, bits: Int, pixelBits: Int, info: UInt32, color: Int, metadataOffset: Int, row: Int)

    private static func pixelFrame(_ data: Data, pixels: NSData) -> (frame: PixelFrame, metadata: Data, offset: Int)? {
        if data.starts(with: mappedMagic) {
            guard data.count >= 12, data.count <= DocumentNaturalWire.maximumReplyBytes else { return nil }
            var reader = DocumentWireReader(data: data)
            guard let offset = try? reader.integer() else { return nil }
            let metadata = Data(data.dropFirst(12))
            guard let frame = splitFrame(metadata, pixelCount: nil), DocumentMappedData.isValid(pixels, offset: offset, count: frame.row * Int(frame.metadata.renderedSize.height)) else { return nil }
            return (frame, metadata, offset)
        }
        guard let frame = splitFrame(data, pixelCount: pixels.length) else { return nil }
        return (frame, data, 0)
    }

    public static func decode(metadata data: Data, pixels: NSData) -> DocumentPDFPage? {
        guard let decoded = pixelFrame(data, pixels: pixels) else { return nil }
        let frame = decoded.frame, data = decoded.metadata
        let space: CGColorSpace
        if frame.color < colorSpaces.count {
            space = colorSpaces[frame.color]
        } else if let display = displayColorSpace(fingerprint: data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset]), data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset].elementsEqual(display.1) {
            space = display.0
        } else {
            return nil
        }
        guard let storage = pixels.copy() as? NSData, let provider = HeapBytes.dataProvider(storage, offset: decoded.offset, count: frame.row * Int(frame.metadata.renderedSize.height)) else { return nil }
        let metadata = frame.metadata
        guard let image = CGImage(width: Int(metadata.renderedSize.width), height: Int(metadata.renderedSize.height), bitsPerComponent: frame.bits, bitsPerPixel: frame.pixelBits, bytesPerRow: frame.row, space: space, bitmapInfo: CGBitmapInfo(rawValue: frame.info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: metadata.imageSize, image: image, pageCount: metadata.pageCount)
    }

    public static func hasDisplayProfileMismatch(metadata data: Data, pixels: NSData) -> Bool {
        guard let decoded = pixelFrame(data, pixels: pixels), decoded.frame.color == Int(UInt32.max) else { return false }
        let frame = decoded.frame, data = decoded.metadata
        guard let display = displayColorSpace(fingerprint: data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset]) else { return true }
        return !data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset].elementsEqual(display.1)
    }

    private static func header(_ data: Data) throws -> (length: Int, bits: Int, pixelBits: Int, info: UInt32, color: Int) {
        var reader = DocumentWireReader(data: data)
        return try (reader.integer(), reader.integer(), reader.integer(), UInt32(reader.integer()), reader.integer())
    }

    private static func splitFrame(_ data: Data, pixelCount: Int?) -> PixelFrame? {
        guard data.count >= headerSize, data.count <= DocumentNaturalWire.maximumReplyBytes, data.starts(with: magic) else { return nil }
        guard let (length, bits, pixelBits, info, color) = try? header(data) else { return nil }
        guard color < colorSpaces.count || color == Int(UInt32.max), validFormat(bits: bits, pixelBits: pixelBits, info: info) else { return nil }
        let metadataOffset = headerSize + (color == Int(UInt32.max) ? Int(CC_SHA256_DIGEST_LENGTH) : 0)
        guard metadataOffset <= data.count, length == data.count - metadataOffset,
              let metadata = DocumentPDFWire.decode(data.subdata(in: data.startIndex + metadataOffset ..< data.endIndex)), metadata.isValid,
              metadata.renderedSize.width.rounded() == metadata.renderedSize.width, metadata.renderedSize.height.rounded() == metadata.renderedSize.height else { return nil }
        let row = Int(metadata.renderedSize.width) * pixelBits / 8
        guard row <= DocumentLimits.maximumPixelBytes / Int(metadata.renderedSize.height), pixelCount == nil || pixelCount == row * Int(metadata.renderedSize.height) else { return nil }
        return (metadata, bits, pixelBits, info, color, metadataOffset, row)
    }

    static func decode(_ data: Data) -> DocumentPDFPage? {
        guard data.count >= headerSize, data.count <= DocumentNaturalWire.maximumReplyBytes, data.starts(with: magic) else { return nil }
        guard let (length, bits, pixelBits, info, color) = try? header(data) else { return nil }
        let space: CGColorSpace
        let metadataOffset: Int
        if color < colorSpaces.count {
            space = colorSpaces[color]
            metadataOffset = headerSize
        } else if color == Int(UInt32.max), data.count >= headerSize + Int(CC_SHA256_DIGEST_LENGTH), let display = displayColorSpace(fingerprint: data[data.startIndex + headerSize ..< data.startIndex + headerSize + Int(CC_SHA256_DIGEST_LENGTH)]),
                  data[data.startIndex + headerSize ..< data.startIndex + headerSize + display.1.count].elementsEqual(display.1) {
            space = display.0
            metadataOffset = headerSize + display.1.count
        } else {
            return nil
        }
        guard length <= data.count - metadataOffset, validFormat(bits: bits, pixelBits: pixelBits, info: info),
              let metadata = DocumentPDFWire.decode(data.subdata(in: data.startIndex + metadataOffset ..< data.startIndex + metadataOffset + length)), metadata.isValid,
              metadata.renderedSize.width.rounded() == metadata.renderedSize.width, metadata.renderedSize.height.rounded() == metadata.renderedSize.height else { return nil }
        let width = Int(metadata.renderedSize.width), height = Int(metadata.renderedSize.height), row = width * pixelBits / 8
        let offset = metadataOffset + length
        guard row <= DocumentLimits.maximumPixelBytes / height, data.count - offset == row * height else { return nil }
        guard let provider = HeapBytes.dataProvider(data, offset: offset, count: row * height) else { return nil }
        guard let image = CGImage(width: width, height: height, bitsPerComponent: bits, bitsPerPixel: pixelBits, bytesPerRow: row, space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: metadata.imageSize, image: image, pageCount: metadata.pageCount)
    }

    static func hasDisplayProfileMismatch(_ data: Data) -> Bool {
        let metadataOffset = headerSize + Int(CC_SHA256_DIGEST_LENGTH)
        guard data.count >= metadataOffset, data.count <= DocumentNaturalWire.maximumReplyBytes, data.starts(with: magic) else { return false }
        guard let (length, bits, pixelBits, info, color) = try? header(data) else { return false }
        guard color == Int(UInt32.max), validFormat(bits: bits, pixelBits: pixelBits, info: info), length <= data.count - metadataOffset,
              let metadata = DocumentPDFWire.decode(data.subdata(in: data.startIndex + metadataOffset ..< data.startIndex + metadataOffset + length)), metadata.isValid,
              metadata.renderedSize.width.rounded() == metadata.renderedSize.width, metadata.renderedSize.height.rounded() == metadata.renderedSize.height else { return false }
        let width = Int(metadata.renderedSize.width), height = Int(metadata.renderedSize.height), row = width * pixelBits / 8
        guard row <= DocumentLimits.maximumPixelBytes / height, data.count - metadataOffset - length == row * height else { return false }
        guard let display = displayColorSpace(fingerprint: data[data.startIndex + headerSize ..< data.startIndex + metadataOffset]) else { return true }
        return !data[data.startIndex + headerSize ..< data.startIndex + metadataOffset].elementsEqual(display.1)
    }
}
