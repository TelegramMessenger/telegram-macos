import AppKit
import CommonCrypto
import IOSurface

public enum DocumentReceivedPDFWire {
    public static let bufferCapacity = 8 * 1024 * 1024

    private static let bufferMagic = Data([68, 79, 67, 82, 65, 83, 84, 3])

    public static func bufferMetadata(_ metadata: Data, pixelCount: Int, capacity: Int) -> Data? {
        guard capacity > 0, capacity <= bufferCapacity, pixelCount <= capacity, splitFrame(metadata, pixelCount: pixelCount) != nil else { return nil }
        return bufferMagic + metadata
    }

    public static func makeBuffer() -> IOSurface? {
        guard let buffer = IOSurface(properties: [.width: 2048, .height: 1024, .bytesPerElement: 4, .bytesPerRow: 8192, .pixelFormat: UInt32(0x42475241)]), validBuffer(buffer) else { return nil }
        memset(buffer.baseAddress, 0, buffer.allocationSize)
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
        var fingerprint = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        fingerprint.withUnsafeMutableBytes { output in
            _ = CC_SHA256(CFDataGetBytePtr(profile), CC_LONG(CFDataGetLength(profile)), output.bindMemory(to: UInt8.self).baseAddress)
        }
        let result = (space, fingerprint)
        cachedDisplayProfile = result
        return result
    }

    public static func encodeSurface(metadata: DocumentPDFMetadata, image: CGImage, reusing: IOSurface? = nil, rejected: () -> Void = {}) -> (metadata: Data, surface: IOSurface)? {
        guard let header = encodeMetadata(metadata: metadata, image: image),
              let source = image.dataProvider?.data, image.bytesPerRow <= CFDataGetLength(source) / image.height,
              let pixels = CFDataGetBytePtr(source) else { rejected(); return nil }
        return withExtendedLifetime(source) {
            encodeSurface(metadata: header, width: image.width, height: image.height, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue, sourceRow: image.bytesPerRow, pixels: pixels, reusing: reusing)
        }
    }

    public static func encodeSurface(metadata data: Data, pixels: NSData, reusing: IOSurface? = nil) -> (metadata: Data, surface: IOSurface)? {
        guard let frame = splitFrame(data, pixelCount: pixels.length) else { return nil }
        let width = Int(frame.metadata.renderedSize.width), height = Int(frame.metadata.renderedSize.height)
        return withExtendedLifetime(pixels) {
            encodeSurface(metadata: data, width: width, height: height, pixelBits: frame.pixelBits, info: frame.info, sourceRow: frame.row, pixels: pixels.bytes, reusing: reusing)
        }
    }

    private static func encodeSurface(metadata: Data, width: Int, height: Int, pixelBits: Int, info: UInt32, sourceRow: Int, pixels: UnsafeRawPointer, reusing: IOSurface?) -> (metadata: Data, surface: IOSurface)? {
        let pixelBytes = pixelBits / 8
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * pixelBytes)
        let format = surfaceFormat(pixelBits: pixelBits, info: info)
        let reusable = reusing.flatMap { surface in
            !surface.isInUse && validSurface(surface, width: width, height: height, pixelBytes: pixelBytes, format: format) ? surface : nil
        }
        guard row <= DocumentLimits.maximumPixelBytes / height,
              let surface = reusable ?? IOSurface(properties: [.width: width, .height: height, .bytesPerElement: pixelBytes, .bytesPerRow: row, .pixelFormat: format]),
              validSurface(surface, width: width, height: height, pixelBytes: pixelBytes, format: format) else { return nil }
        initializePixels(source: pixels, sourceRow: sourceRow, target: surface.baseAddress, targetRow: surface.bytesPerRow, activeRow: width * pixelBytes, height: height, allocationSize: surface.allocationSize)
        return (metadata, surface)
    }

    public static func initializePixels(source: UnsafeRawPointer, sourceRow: Int, target: UnsafeMutableRawPointer, targetRow: Int, activeRow: Int, height: Int, allocationSize: Int) {
        if sourceRow == activeRow && targetRow == activeRow {
            memcpy(target, source, activeRow * height)
        } else {
            for y in 0 ..< height {
                let row = target.advanced(by: y * targetRow)
                memcpy(row, source.advanced(by: y * sourceRow), activeRow)
                if targetRow > activeRow { memset(row.advanced(by: activeRow), 0, targetRow - activeRow) }
            }
        }
        let count = targetRow * height
        if allocationSize > count { memset(target.advanced(by: count), 0, allocationSize - count) }
        #if DEBUG
        testDidClearPixels?((targetRow - activeRow) * height + allocationSize - count)
        #endif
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
        surface.incrementUseCount()
        let owner = Unmanaged.passRetained(surface)
        guard let provider = CGDataProvider(dataInfo: owner.toOpaque(), data: surface.baseAddress, size: row * height, releaseData: { info, _, _ in
            if let info {
                let surface = Unmanaged<IOSurface>.fromOpaque(info).takeRetainedValue()
                surface.decrementUseCount()
            }
        }) else { surface.decrementUseCount(); owner.release(); return nil }
        let metadata = frame.metadata
        guard let image = CGImage(width: width, height: height, bitsPerComponent: frame.bits, bitsPerPixel: frame.pixelBits, bytesPerRow: row, space: space, bitmapInfo: CGBitmapInfo(rawValue: frame.info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: metadata.imageSize, image: image, text: metadata.text, pageCount: metadata.pageCount, pageSize: metadata.pageSize)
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
        guard let parts = encodeParts(metadata: metadata, image: image) else { return nil }
        var result = parts.metadata
        result.append(parts.pixels as Data)
        return result
    }

    public static func encodeParts(metadata: DocumentPDFMetadata, image: CGImage) -> (metadata: Data, pixels: NSData)? {
        guard let result = encodeMetadata(metadata: metadata, image: image) else { return nil }
        let row = image.width * image.bitsPerPixel / 8
        guard let source = image.dataProvider?.data, image.bytesPerRow <= CFDataGetLength(source) / image.height,
              let pixels = CFDataGetBytePtr(source) else { return nil }
        if image.bytesPerRow == row, CFDataGetLength(source) == row * image.height {
            return (metadata: result, pixels: source as NSData)
        }
        #if DEBUG
        testDidCompactPixels?(row * image.height)
        #endif
        var compact = Data(count: row * image.height)
        compact.withUnsafeMutableBytes { bytes in
            for y in 0 ..< image.height {
                memcpy(bytes.baseAddress!.advanced(by: y * row), pixels.advanced(by: y * image.bytesPerRow), row)
            }
        }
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
        let metadataOffset = headerSize + fingerprint.count
        let offset = metadataOffset + metadataBytes.count
        var result = Data(count: offset)
        result.withUnsafeMutableBytes { bytes in
            _ = magic.copyBytes(to: bytes.bindMemory(to: UInt8.self))
            for (index, value) in [UInt32(metadataBytes.count), UInt32(image.bitsPerComponent), UInt32(image.bitsPerPixel), image.bitmapInfo.rawValue, color].enumerated() {
                bytes.storeBytes(of: value.littleEndian, toByteOffset: 8 + index * 4, as: UInt32.self)
            }
            _ = fingerprint.copyBytes(to: UnsafeMutableRawBufferPointer(rebasing: bytes[headerSize ..< metadataOffset]).bindMemory(to: UInt8.self))
            _ = metadataBytes.copyBytes(to: UnsafeMutableRawBufferPointer(rebasing: bytes[metadataOffset ..< offset]).bindMemory(to: UInt8.self))
        }
        return result
    }

    public static func decode(metadata data: Data, pixels: Data) -> DocumentPDFPage? {
        decode(metadata: data, pixels: pixels as NSData)
    }

    public static func mappedMetadata(_ metadata: Data, pixels: DocumentMappedData) -> Data? {
        guard splitFrame(metadata, pixelCount: pixels.count) != nil, DocumentMappedData.isValid(pixels.data, offset: pixels.offset, count: pixels.count) else { return nil }
        var result = mappedMagic
        var offset = UInt32(pixels.offset).littleEndian
        withUnsafeBytes(of: &offset) { result.append(contentsOf: $0) }
        result.append(metadata)
        return result
    }

    private typealias PixelFrame = (metadata: DocumentPDFMetadata, bits: Int, pixelBits: Int, info: UInt32, color: Int, metadataOffset: Int, row: Int)

    private static func pixelFrame(_ data: Data, pixels: NSData) -> (frame: PixelFrame, metadata: Data, offset: Int)? {
        if data.starts(with: mappedMagic) {
            guard data.count >= 12, data.count <= DocumentNaturalWire.maximumReplyBytes else { return nil }
            let offset = data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self))) }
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
        guard let storage = pixels.copy() as? NSData else { return nil }
        let owner = Unmanaged.passRetained(storage)
        guard let provider = CGDataProvider(dataInfo: owner.toOpaque(), data: storage.bytes.advanced(by: decoded.offset), size: frame.row * Int(frame.metadata.renderedSize.height), releaseData: { info, _, _ in
            if let info { Unmanaged<NSData>.fromOpaque(info).release() }
        }) else { owner.release(); return nil }
        let metadata = frame.metadata
        guard let image = CGImage(width: Int(metadata.renderedSize.width), height: Int(metadata.renderedSize.height), bitsPerComponent: frame.bits, bitsPerPixel: frame.pixelBits, bytesPerRow: frame.row, space: space, bitmapInfo: CGBitmapInfo(rawValue: frame.info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: metadata.imageSize, image: image, text: metadata.text, pageCount: metadata.pageCount, pageSize: metadata.pageSize)
    }

    public static func hasDisplayProfileMismatch(metadata data: Data, pixels: Data) -> Bool {
        hasDisplayProfileMismatch(metadata: data, pixels: pixels as NSData)
    }

    public static func hasDisplayProfileMismatch(metadata data: Data, pixels: NSData) -> Bool {
        guard let decoded = pixelFrame(data, pixels: pixels), decoded.frame.color == Int(UInt32.max) else { return false }
        let frame = decoded.frame, data = decoded.metadata
        guard let display = displayColorSpace(fingerprint: data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset]) else { return true }
        return !data[data.startIndex + headerSize ..< data.startIndex + frame.metadataOffset].elementsEqual(display.1)
    }

    private static func splitFrame(_ data: Data, pixelCount: Int?) -> PixelFrame? {
        guard data.count >= headerSize, data.count <= DocumentNaturalWire.maximumReplyBytes, data.starts(with: magic) else { return nil }
        let fields = data.withUnsafeBytes { bytes in
            (0 ..< 5).map { Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 8 + $0 * 4, as: UInt32.self))) }
        }
        let length = fields[0], bits = fields[1], pixelBits = fields[2], info = UInt32(fields[3]), color = fields[4]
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
        let fields = data.withUnsafeBytes { bytes in
            (0 ..< 5).map { Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 8 + $0 * 4, as: UInt32.self))) }
        }
        let length = fields[0], bits = fields[1], pixelBits = fields[2], info = UInt32(fields[3]), color = fields[4]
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
        let storage = data as NSData
        let owner = Unmanaged.passRetained(storage)
        guard let provider = CGDataProvider(dataInfo: owner.toOpaque(), data: storage.bytes.advanced(by: offset), size: row * height, releaseData: { info, _, _ in
            if let info { Unmanaged<NSData>.fromOpaque(info).release() }
        }) else { owner.release(); return nil }
        guard let image = CGImage(width: width, height: height, bitsPerComponent: bits, bitsPerPixel: pixelBits, bytesPerRow: row, space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: metadata.imageSize, image: image, text: metadata.text, pageCount: metadata.pageCount, pageSize: metadata.pageSize)
    }

    static func hasDisplayProfileMismatch(_ data: Data) -> Bool {
        let metadataOffset = headerSize + Int(CC_SHA256_DIGEST_LENGTH)
        guard data.count >= metadataOffset, data.count <= DocumentNaturalWire.maximumReplyBytes, data.starts(with: magic) else { return false }
        let fields = data.withUnsafeBytes { bytes in
            (0 ..< 5).map { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 8 + $0 * 4, as: UInt32.self)) }
        }
        let length = Int(fields[0]), bits = Int(fields[1]), pixelBits = Int(fields[2])
        guard fields[4] == UInt32.max, validFormat(bits: bits, pixelBits: pixelBits, info: fields[3]), length <= data.count - metadataOffset,
              let metadata = DocumentPDFWire.decode(data.subdata(in: data.startIndex + metadataOffset ..< data.startIndex + metadataOffset + length)), metadata.isValid,
              metadata.renderedSize.width.rounded() == metadata.renderedSize.width, metadata.renderedSize.height.rounded() == metadata.renderedSize.height else { return false }
        let width = Int(metadata.renderedSize.width), height = Int(metadata.renderedSize.height), row = width * pixelBits / 8
        guard row <= DocumentLimits.maximumPixelBytes / height, data.count - metadataOffset - length == row * height else { return false }
        guard let display = displayColorSpace(fingerprint: data[data.startIndex + headerSize ..< data.startIndex + metadataOffset]) else { return true }
        return !data[data.startIndex + headerSize ..< data.startIndex + metadataOffset].elementsEqual(display.1)
    }
}
