import Foundation

private struct ImageDecodeWireWriter {
    var data: Data

    init(capacity: Int = 64) { data = Data(capacity: capacity) }
    mutating func putByte(_ value: UInt8) { data.append(value) }
    mutating func putFlag(_ value: Bool) { data.append(value ? 1 : 0) }
    mutating func putDouble(_ value: Double) { put(value.bitPattern) }
    mutating func putBytes(_ value: Data) { put(UInt32(value.count)); data.append(value) }
    mutating func putString(_ value: String) { putBytes(Data(value.utf8)) }

    mutating func put<T: FixedWidthInteger>(_ value: T) {
        for shift in stride(from: T.bitWidth - 8, through: 0, by: -8) {
            data.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }
}

private struct ImageDecodeWireReader {
    let data: Data
    private(set) var offset: Int

    init(_ data: Data) { self.data = data; offset = data.startIndex }
    var remaining: Int { data.endIndex - offset }
    var isAtEnd: Bool { offset == data.endIndex }

    mutating func takeByte() -> UInt8? {
        guard remaining >= 1 else { return nil }
        defer { offset += 1 }
        return data[offset]
    }

    mutating func takeFlag() -> Bool? {
        guard let byte = takeByte(), byte <= 1 else { return nil }
        return byte == 1
    }

    mutating func take<T: FixedWidthInteger>(_ type: T.Type = T.self) -> T? {
        let size = T.bitWidth / 8
        guard remaining >= size else { return nil }
        var raw: UInt64 = 0
        for index in offset ..< offset + size {
            raw = (raw << 8) | UInt64(data[index])
        }
        offset += size
        return T(truncatingIfNeeded: raw)
    }

    mutating func takeDouble() -> Double? {
        take(UInt64.self).map(Double.init(bitPattern:))
    }

    mutating func takeBytes(maximum: Int) -> Data? {
        guard let rawCount = take(UInt32.self) else { return nil }
        let count = Int(rawCount)
        guard count >= 0, count <= maximum, count <= remaining else { return nil }
        let slice = Data(data[offset ..< offset + count])
        offset += count
        return slice
    }

    mutating func takeString(maximum: Int) -> String? {
        takeBytes(maximum: maximum).flatMap { String(data: $0, encoding: .utf8) }
    }
}

public enum ImageDecodePropertyValue: Equatable {
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case string(String)
    case array([ImageDecodePropertyValue])
    case dictionary([String: ImageDecodePropertyValue])

    private static let maximumDepth = 6
    private static let maximumDictionaryCount = 128
    private static let maximumArrayCount = 256
    private static let maximumKeyBytes = 256
    private static let maximumStringBytes = 1024
    private static let maximumNodes = 4096
    private static let maximumScalarBytes = 256 * 1024

    public static func filter(_ properties: [String: ImageDecodePropertyValue], depth: Int = 0, skippingInvalidProperties: Bool = false) -> [String: ImageDecodePropertyValue]? {
        var nodes = maximumNodes
        var bytes = maximumScalarBytes

        func filterDictionary(_ dictionary: [String: ImageDecodePropertyValue], depth: Int) -> [String: ImageDecodePropertyValue]? {
            guard depth < maximumDepth, dictionary.count <= maximumDictionaryCount else { return nil }
            var result: [String: ImageDecodePropertyValue] = [:]
            for (key, value) in dictionary {
                let keyBytes = key.utf8.count
                nodes -= 1
                bytes -= keyBytes
                guard nodes >= 0, bytes >= 0, keyBytes <= maximumKeyBytes,
                      let filtered = filterValue(value, depth: depth) else { return nil }
                result[key] = filtered
                guard nodes >= 0, bytes >= 0 else { return nil }
            }
            return result
        }

        func filterValue(_ value: ImageDecodePropertyValue, depth: Int) -> ImageDecodePropertyValue? {
            switch value {
            case let .int(number):
                bytes -= 8
                return bytes >= 0 ? .int(number) : nil
            case let .double(number):
                bytes -= 8
                return number.isFinite && bytes >= 0 ? .double(number) : nil
            case let .bool(flag):
                bytes -= 8
                return bytes >= 0 ? .bool(flag) : nil
            case let .string(text):
                let textBytes = text.utf8.count
                bytes -= textBytes
                return textBytes <= maximumStringBytes && bytes >= 0 ? .string(text) : nil
            case let .dictionary(nested):
                return filterDictionary(nested, depth: depth + 1).map(ImageDecodePropertyValue.dictionary)
            case let .array(items):
                guard items.count <= maximumArrayCount else { return nil }
                nodes -= items.count
                guard nodes >= 0 else { return nil }
                var filtered: [ImageDecodePropertyValue] = []
                filtered.reserveCapacity(items.count)
                for item in items {
                    if case .array = item { return nil }
                    guard let entry = filterValue(item, depth: depth) else { return nil }
                    filtered.append(entry)
                }
                return .array(filtered)
            }
        }

        if skippingInvalidProperties {
            if let filtered = filterDictionary(properties, depth: depth) { return filtered }
            nodes = maximumNodes
            bytes = maximumScalarBytes
            guard depth < maximumDepth, properties.count <= maximumDictionaryCount else { return nil }
            var result: [String: ImageDecodePropertyValue] = [:]
            for (key, value) in properties {
                let savedNodes = nodes, savedBytes = bytes
                if let filtered = filterDictionary([key: value], depth: depth) {
                    result[key] = filtered[key]
                } else {
                    nodes = savedNodes
                    bytes = savedBytes
                }
            }
            return result
        }
        return filterDictionary(properties, depth: depth)
    }

    public static func hasValidDurations(_ properties: [String: ImageDecodePropertyValue]) -> Bool {
        func valid(_ value: ImageDecodePropertyValue?) -> Bool {
            switch value {
            case let .int(n)?: return (0 ... 86400).contains(n)
            case let .double(d)?: return d.isFinite && (0 ... 86400).contains(d)
            default: return true
            }
        }
        for key in ["duration", "DelayTime", "UnclampedDelayTime"] where !valid(properties[key]) { return false }
        if case let .dictionary(gif)? = properties["{GIF}"] {
            for key in ["DelayTime", "UnclampedDelayTime"] where !valid(gif[key]) { return false }
        }
        return true
    }

    fileprivate static func encodeDictionary(_ dictionary: [String: ImageDecodePropertyValue], into writer: inout ImageDecodeWireWriter) -> Bool {
        guard dictionary.count <= maximumDictionaryCount else { return false }
        writer.put(UInt16(dictionary.count))
        for key in dictionary.keys.sorted() {
            guard key.utf8.count <= maximumKeyBytes, let value = dictionary[key] else { return false }
            writer.putString(key)
            guard encodeValue(value, into: &writer) else { return false }
        }
        return true
    }

    private static func encodeValue(_ value: ImageDecodePropertyValue, into writer: inout ImageDecodeWireWriter) -> Bool {
        switch value {
        case let .int(number):
            writer.putByte(1); writer.put(number); return true
        case let .double(number):
            guard number.isFinite else { return false }
            writer.putByte(2); writer.putDouble(number); return true
        case let .bool(flag):
            writer.putByte(3); writer.putFlag(flag); return true
        case let .string(text):
            guard text.utf8.count <= maximumStringBytes else { return false }
            writer.putByte(4); writer.putString(text); return true
        case let .array(items):
            guard items.count <= maximumArrayCount else { return false }
            writer.putByte(5); writer.put(UInt16(items.count))
            return items.allSatisfy { encodeValue($0, into: &writer) }
        case let .dictionary(nested):
            writer.putByte(6)
            return encodeDictionary(nested, into: &writer)
        }
    }

    fileprivate static func decodeDictionary(from reader: inout ImageDecodeWireReader) -> [String: ImageDecodePropertyValue]? {
        var nodes = maximumNodes
        var bytes = maximumScalarBytes

        func readDictionary(depth: Int) -> [String: ImageDecodePropertyValue]? {
            guard depth < maximumDepth, let rawCount = reader.take(UInt16.self) else { return nil }
            let count = Int(rawCount)
            guard count <= maximumDictionaryCount else { return nil }
            var result: [String: ImageDecodePropertyValue] = [:]
            result.reserveCapacity(count)
            for _ in 0 ..< count {
                guard let key = reader.takeString(maximum: maximumKeyBytes) else { return nil }
                nodes -= 1; bytes -= key.utf8.count
                guard nodes >= 0, bytes >= 0, result[key] == nil,
                      let value = readValue(depth: depth) else { return nil }
                result[key] = value
                guard nodes >= 0, bytes >= 0 else { return nil }
            }
            return result
        }

        func readValue(depth: Int) -> ImageDecodePropertyValue? {
            guard let tag = reader.takeByte() else { return nil }
            switch tag {
            case 1:
                guard let value = reader.take(Int64.self) else { return nil }
                bytes -= 8
                return bytes >= 0 ? .int(value) : nil
            case 2:
                guard let value = reader.takeDouble(), value.isFinite else { return nil }
                bytes -= 8
                return bytes >= 0 ? .double(value) : nil
            case 3:
                guard let value = reader.takeFlag() else { return nil }
                bytes -= 8
                return bytes >= 0 ? .bool(value) : nil
            case 4:
                guard let text = reader.takeString(maximum: maximumStringBytes) else { return nil }
                bytes -= text.utf8.count
                return bytes >= 0 ? .string(text) : nil
            case 5:
                guard let rawCount = reader.take(UInt16.self) else { return nil }
                let count = Int(rawCount)
                guard count <= maximumArrayCount else { return nil }
                nodes -= count
                guard nodes >= 0 else { return nil }
                var items: [ImageDecodePropertyValue] = []
                items.reserveCapacity(count)
                for _ in 0 ..< count {
                    guard let entry = readValue(depth: depth) else { return nil }
                    if case .array = entry { return nil }
                    items.append(entry)
                }
                return .array(items)
            case 6:
                return readDictionary(depth: depth + 1).map(ImageDecodePropertyValue.dictionary)
            default:
                return nil
            }
        }

        return readDictionary(depth: 0)
    }
}

public struct ImageDecodeSVGSlotPayload: Hashable {
    public static let maximumSlotBytes = 4 * 1024 * 1024
    public static let maximumTotalBytes = 16 * 1024 * 1024
    public static let maximumCount = 16

    public let pixels: Data
    public let width: Int
    public let height: Int
    public let pattern: Bool

    public init?(width: Int, height: Int, pattern: Bool, pixels: Data) {
        guard ImageDecodeLimits.validOutput(width: width, height: height) else { return nil }
        let (pixelCount, areaOverflow) = width.multipliedReportingOverflow(by: height)
        let (byteCount, bytesOverflow) = pixelCount.multipliedReportingOverflow(by: 4)
        guard !areaOverflow, !bytesOverflow, byteCount <= Self.maximumSlotBytes, pixels.count == byteCount else { return nil }
        self.width = width; self.height = height; self.pattern = pattern; self.pixels = pixels
    }
}

public enum ImageDecodePixelFormat: UInt8, Equatable, CaseIterable {
    case bgra8888 = 1
    case rgba16Unorm = 2
    case rgba16Float = 3

    public var bitsPerComponent: Int { self == .bgra8888 ? 8 : 16 }
    public var bytesPerPixel: Int { self == .bgra8888 ? 4 : 8 }

    public var fourCC: UInt32 {
        switch self {
        case .bgra8888: return 0x42475241
        case .rgba16Unorm: return 0x52473136
        case .rgba16Float: return 0x52476841
        }
    }

    public init?(namedColorSpace: ImageDecodeNamedColorSpace?, bitsPerComponent: Int) {
        switch bitsPerComponent {
        case 8:
            guard namedColorSpace != .extendedLinearSRGB else { return nil }
            self = .bgra8888
        case 16:
            guard let namedColorSpace, namedColorSpace != .sRGB else { return nil }
            self = namedColorSpace == .extendedLinearSRGB ? .rgba16Float : .rgba16Unorm
        default:
            return nil
        }
    }
}

public struct ImageDecodeRequestOptions: Hashable {
    public var maxPixelSize: Int
    public var frameIndex: Int
    public var thumbnail: Bool
    public var transform: Bool
    public var incremental: Bool
    public var probeOnly: Bool
    public var format: ImageDecodeFormat
    public var width: Double?
    public var height: Double?
    public var stickerSide: Double
    public var scale: Double
    public var backgroundRGBA: [Double]?
    public var foregroundRGBA: [Double]?
    public var opaque: Bool
    public var svgSlots: [ImageDecodeSVGSlotPayload]
    public var gifSession: Bool
    public var webPSession: Bool
    public var displayColorSpaceProfile: Data?
    public var preserveSourceColorSpace: Bool
    public var preserveSourceBitDepth: Bool
    public var restrictImageFormats: Bool

    public init(maxPixelSize: Int = 4096, frameIndex: Int = 0, thumbnail: Bool = true, transform: Bool = true, incremental: Bool = false, probeOnly: Bool = false, format: ImageDecodeFormat = .automatic, width: Double? = nil, height: Double? = nil, stickerSide: Double = 512, scale: Double = 1, backgroundRGBA: [Double]? = nil, foregroundRGBA: [Double]? = nil, opaque: Bool = false, svgSlots: [ImageDecodeSVGSlotPayload] = [], gifSession: Bool = false, webPSession: Bool = false, displayColorSpaceProfile: Data? = nil, preserveSourceColorSpace: Bool = false, preserveSourceBitDepth: Bool = false, restrictImageFormats: Bool = false) {
        self.maxPixelSize = maxPixelSize; self.frameIndex = frameIndex; self.thumbnail = thumbnail
        self.transform = transform; self.incremental = incremental; self.probeOnly = probeOnly
        self.format = format; self.width = width; self.height = height; self.stickerSide = stickerSide
        self.scale = scale; self.backgroundRGBA = backgroundRGBA; self.foregroundRGBA = foregroundRGBA
        self.opaque = opaque; self.svgSlots = svgSlots; self.gifSession = gifSession
        self.webPSession = webPSession; self.displayColorSpaceProfile = displayColorSpaceProfile
        self.preserveSourceColorSpace = preserveSourceColorSpace; self.preserveSourceBitDepth = preserveSourceBitDepth
        self.restrictImageFormats = restrictImageFormats
    }

    public var resolvedWidth: Double { width ?? Double(maxPixelSize) }
    public var resolvedHeight: Double { height ?? Double(maxPixelSize) }
    public var operation: ImageDecodeOperation { probeOnly || format == .svgSlots ? .probe : .decode }
    public var slotBytes: Int { svgSlots.reduce(0) { $0 + $1.pixels.count } }

    public var isValid: Bool {
        guard maxPixelSize > 0, maxPixelSize <= ImageDecodeLimits.maximumSide,
              frameIndex >= 0, frameIndex < ImageDecodeLimits.maximumFrames,
              (width == nil) == (height == nil),
              scale.isFinite, scale > 0, scale <= 4,
              stickerSide.isFinite, (1 ... 65536).contains(stickerSide) else { return false }
        let targetWidth = resolvedWidth, targetHeight = resolvedHeight
        guard targetWidth.isFinite, targetHeight.isFinite, targetWidth > 0, targetHeight > 0,
              targetWidth * scale <= Double(ImageDecodeLimits.maximumSide),
              targetHeight * scale <= Double(ImageDecodeLimits.maximumSide) else { return false }
        if format != .automatic && format != .webP && format.pluginImageType == nil,
           !ImageDecodeLimits.validOutput(width: Int(ceil(targetWidth * scale)), height: Int(ceil(targetHeight * scale))) {
            return false
        }
        if let backgroundRGBA, (backgroundRGBA.count != 4 || !backgroundRGBA.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 })) { return false }
        if let foregroundRGBA, (foregroundRGBA.count != 4 || !foregroundRGBA.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 })) { return false }
        guard svgSlots.count <= ImageDecodeSVGSlotPayload.maximumCount else { return false }
        var totalSlots = 0
        for slot in svgSlots {
            guard ImageDecodeSVGSlotPayload(width: slot.width, height: slot.height, pattern: slot.pattern, pixels: slot.pixels) != nil,
                  slot.pixels.count <= ImageDecodeSVGSlotPayload.maximumTotalBytes - totalSlots else { return false }
            totalSlots += slot.pixels.count
        }
        guard !preserveSourceColorSpace || displayColorSpaceProfile == nil else { return false }
        if let profile = displayColorSpaceProfile, (profile.isEmpty || profile.count > ImageDecodeLimits.maximumColorSpaceBytes) { return false }
        if format.pluginImageType != nil {
            guard maxPixelSize <= ImageDecodeLimits.maximumPluginImageSide, frameIndex == 0, !incremental,
                  !gifSession, !webPSession, !preserveSourceColorSpace, !preserveSourceBitDepth,
                  displayColorSpaceProfile == nil, svgSlots.isEmpty else { return false }
        }
        if gifSession && (format != .automatic || incremental) { return false }
        if webPSession && ((format != .automatic && format != .webP) || incremental || gifSession) { return false }
        return true
    }

    public func isValid(forInputData data: Data) -> Bool {
        guard isValid, !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes else { return false }
        return format.pluginImageType == nil || format.permitsPluginImageData(data)
    }

    public func requestCost(inputBytes: Int) -> Int? {
        guard isValid, inputBytes > 0, inputBytes <= ImageDecodeLimits.maximumInputBytes else { return nil }
        let (first, o1) = inputBytes.addingReportingOverflow(slotBytes)
        let (total, o2) = first.addingReportingOverflow(displayColorSpaceProfile?.count ?? 0)
        return o1 || o2 ? nil : total
    }

    fileprivate func encode(into writer: inout ImageDecodeWireWriter) {
        writer.put(UInt16(maxPixelSize))
        writer.put(UInt16(frameIndex))
        writer.putByte(UInt8(format.rawValue))
        var flags: UInt16 = 0
        if thumbnail { flags |= 1 << 0 }
        if transform { flags |= 1 << 1 }
        if incremental { flags |= 1 << 2 }
        if probeOnly { flags |= 1 << 3 }
        if opaque { flags |= 1 << 4 }
        if gifSession { flags |= 1 << 5 }
        if webPSession { flags |= 1 << 6 }
        if preserveSourceColorSpace { flags |= 1 << 7 }
        if preserveSourceBitDepth { flags |= 1 << 8 }
        if restrictImageFormats { flags |= 1 << 9 }
        if width != nil && height != nil { flags |= 1 << 10 }
        if backgroundRGBA != nil { flags |= 1 << 11 }
        if foregroundRGBA != nil { flags |= 1 << 12 }
        if displayColorSpaceProfile != nil { flags |= 1 << 13 }
        writer.put(flags)
        writer.putDouble(scale)
        writer.putDouble(stickerSide)
        if let width, let height { writer.putDouble(width); writer.putDouble(height) }
        if let backgroundRGBA { backgroundRGBA.forEach { writer.putDouble($0) } }
        if let foregroundRGBA { foregroundRGBA.forEach { writer.putDouble($0) } }
        if let profile = displayColorSpaceProfile { writer.putBytes(profile) }
        writer.putByte(UInt8(svgSlots.count))
        for slot in svgSlots {
            writer.put(UInt16(slot.width)); writer.put(UInt16(slot.height))
            writer.putFlag(slot.pattern); writer.putBytes(slot.pixels)
        }
    }

    fileprivate init?(from reader: inout ImageDecodeWireReader) {
        guard let rawMax = reader.take(UInt16.self), let rawFrame = reader.take(UInt16.self),
              let rawFormat = reader.takeByte(), let format = ImageDecodeFormat(rawValue: Int(rawFormat)),
              let flags = reader.take(UInt16.self), flags & ~((1 << 14) - 1) == 0,
              let scale = reader.takeDouble(), let stickerSide = reader.takeDouble() else { return nil }
        var width: Double?, height: Double?
        if flags & (1 << 10) != 0 {
            guard let w = reader.takeDouble(), let h = reader.takeDouble() else { return nil }
            width = w; height = h
        }
        func readColor(_ bit: UInt16) -> ([Double]?, Bool) {
            guard flags & bit != 0 else { return (nil, true) }
            guard let r = reader.takeDouble(), let g = reader.takeDouble(),
                  let b = reader.takeDouble(), let a = reader.takeDouble() else { return (nil, false) }
            return ([r, g, b, a], true)
        }
        let (bg, bgOK) = readColor(1 << 11)
        let (fg, fgOK) = readColor(1 << 12)
        guard bgOK, fgOK else { return nil }
        var profile: Data?
        if flags & (1 << 13) != 0 {
            guard let bytes = reader.takeBytes(maximum: ImageDecodeLimits.maximumColorSpaceBytes) else { return nil }
            profile = bytes
        }
        guard let rawSlotCount = reader.takeByte(), rawSlotCount <= UInt8(ImageDecodeSVGSlotPayload.maximumCount) else { return nil }
        var slots: [ImageDecodeSVGSlotPayload] = []
        slots.reserveCapacity(Int(rawSlotCount))
        var total = 0
        for _ in 0 ..< rawSlotCount {
            guard let w = reader.take(UInt16.self), let h = reader.take(UInt16.self),
                  let pattern = reader.takeFlag(),
                  let pixels = reader.takeBytes(maximum: ImageDecodeSVGSlotPayload.maximumSlotBytes),
                  let slot = ImageDecodeSVGSlotPayload(width: Int(w), height: Int(h), pattern: pattern, pixels: pixels),
                  pixels.count <= ImageDecodeSVGSlotPayload.maximumTotalBytes - total else { return nil }
            total += pixels.count
            slots.append(slot)
        }
        self.init(maxPixelSize: Int(rawMax), frameIndex: Int(rawFrame), thumbnail: flags & (1 << 0) != 0, transform: flags & (1 << 1) != 0, incremental: flags & (1 << 2) != 0, probeOnly: flags & (1 << 3) != 0, format: format, width: width, height: height, stickerSide: stickerSide, scale: scale, backgroundRGBA: bg, foregroundRGBA: fg, opaque: flags & (1 << 4) != 0, svgSlots: slots, gifSession: flags & (1 << 5) != 0, webPSession: flags & (1 << 6) != 0, displayColorSpaceProfile: profile, preserveSourceColorSpace: flags & (1 << 7) != 0, preserveSourceBitDepth: flags & (1 << 8) != 0, restrictImageFormats: flags & (1 << 9) != 0)
        guard isValid else { return nil }
    }
}

public enum ImageDecodeOperation: UInt16, Equatable, CaseIterable {
    case probe = 1
    case decode = 2

    public static let maximumOptionsBytes = ImageDecodeSVGSlotPayload.maximumTotalBytes + ImageDecodeLimits.maximumColorSpaceBytes + 4096
    public var maximumRequestBytes: Int { 4 + ImageDecodeLimits.maximumInputBytes + Self.maximumOptionsBytes }
    public var maximumReplyBytes: Int {
        switch self {
        case .probe: return 512 * 1024
        case .decode: return ImageDecodeLimits.maximumOutputBytes + ImageDecodeLimits.maximumColorSpaceBytes + 512 * 1024
        }
    }
}

public struct ImageDecodeRequest: Equatable {
    public let data: Data
    public let options: ImageDecodeRequestOptions

    public init?(data: Data, options: ImageDecodeRequestOptions) {
        guard options.isValid(forInputData: data) else { return nil }
        self.data = data; self.options = options
    }

    public var operation: ImageDecodeOperation { options.operation }

    public func encode() -> (operation: ImageDecodeOperation, body: Data)? {
        guard options.isValid(forInputData: data) else { return nil }
        var writer = ImageDecodeWireWriter(capacity: 64 + data.count + options.slotBytes)
        options.encode(into: &writer)
        writer.putBytes(data)
        return (operation, writer.data)
    }

    public init?(_ operation: ImageDecodeOperation, body: Data) {
        guard body.count <= operation.maximumRequestBytes else { return nil }
        var reader = ImageDecodeWireReader(body)
        guard let options = ImageDecodeRequestOptions(from: &reader),
              options.operation == operation,
              let data = reader.takeBytes(maximum: ImageDecodeLimits.maximumInputBytes),
              reader.isAtEnd else { return nil }
        self.init(data: data, options: options)
    }
}

public struct ImageDecodeProbeMetadata: Equatable {
    public let width: Int
    public let height: Int
    public let frameCount: Int
    public let orientation: Int
    public let typeIdentifier: String?
    public let properties: [String: ImageDecodePropertyValue]

    public init?(width: Int, height: Int, frameCount: Int = 1, orientation: Int = 1, typeIdentifier: String? = nil, properties: [String: ImageDecodePropertyValue] = [:]) {
        guard ImageDecodeLimits.validSource(width: width, height: height),
              ImageDecodeLimits.validFrameCount(frameCount),
              (1 ... 8).contains(orientation),
              typeIdentifier == nil || typeIdentifier!.utf8.count <= 256,
              var filtered = ImageDecodePropertyValue.filter(properties) else { return nil }
        if filtered["PixelWidth"] != nil { filtered["PixelWidth"] = .int(Int64(width)) }
        if filtered["PixelHeight"] != nil { filtered["PixelHeight"] = .int(Int64(height)) }
        if filtered["Orientation"] != nil { filtered["Orientation"] = .int(Int64(orientation)) }
        guard ImageDecodePropertyValue.hasValidDurations(filtered) else { return nil }
        self.width = width; self.height = height; self.frameCount = frameCount
        self.orientation = orientation; self.typeIdentifier = typeIdentifier; self.properties = filtered
    }

    fileprivate func encode(into writer: inout ImageDecodeWireWriter) -> Bool {
        writer.put(UInt32(width)); writer.put(UInt32(height))
        writer.put(UInt16(frameCount)); writer.putByte(UInt8(orientation))
        if let typeIdentifier { writer.putFlag(true); writer.putString(typeIdentifier) } else { writer.putFlag(false) }
        return ImageDecodePropertyValue.encodeDictionary(properties, into: &writer)
    }

    fileprivate init?(from reader: inout ImageDecodeWireReader) {
        guard let rawW = reader.take(UInt32.self), let rawH = reader.take(UInt32.self),
              let rawCount = reader.take(UInt16.self), let rawOrient = reader.takeByte(),
              let hasType = reader.takeFlag() else { return nil }
        var type: String?
        if hasType {
            guard let text = reader.takeString(maximum: 256) else { return nil }
            type = text
        }
        guard let properties = ImageDecodePropertyValue.decodeDictionary(from: &reader) else { return nil }
        self.init(width: Int(rawW), height: Int(rawH), frameCount: Int(rawCount), orientation: Int(rawOrient), typeIdentifier: type, properties: properties)
    }
}

public struct ImageDecodeRasterReply: Equatable {
    public let metadata: ImageDecodeProbeMetadata
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let rowBytes: Int
    public let pixelFormat: ImageDecodePixelFormat
    public let opaque: Bool
    public let namedColorSpace: ImageDecodeNamedColorSpace?
    public let sourceBitsPerComponent: Int?
    public let colorSpaceProfile: Data?
    public let hasSurface: Bool
    public let pixels: Data?

    public init?(metadata: ImageDecodeProbeMetadata, pixelWidth: Int, pixelHeight: Int, rowBytes: Int, pixelFormat: ImageDecodePixelFormat = .bgra8888, opaque: Bool = false, namedColorSpace: ImageDecodeNamedColorSpace? = nil, sourceBitsPerComponent: Int? = nil, colorSpaceProfile: Data? = nil, hasSurface: Bool = false, pixels: Data? = nil, maximumPixelSize: Int = ImageDecodeLimits.maximumSide) {
        guard !(hasSurface && pixels != nil), hasSurface || pixels != nil else { return nil }
        if let colorSpaceProfile {
            guard !colorSpaceProfile.isEmpty, colorSpaceProfile.count <= ImageDecodeLimits.maximumColorSpaceBytes, namedColorSpace == nil else { return nil }
        }
        if let sourceBitsPerComponent {
            guard sourceBitsPerComponent == 8, let namedColorSpace, namedColorSpace != .extendedLinearSRGB else { return nil }
        }
        let expectedBits = sourceBitsPerComponent ?? (namedColorSpace?.bitsPerComponent ?? 8)
        guard pixelFormat.bitsPerComponent == expectedBits, pixelFormat.bytesPerPixel == expectedBits / 2 else { return nil }
        if hasSurface {
            let (required, overflow) = rowBytes.multipliedReportingOverflow(by: pixelHeight)
            guard !overflow, ImageDecodeLimits.validSurfaceGeometry(width: pixelWidth, height: pixelHeight, bytesPerPixel: pixelFormat.bytesPerPixel, rowBytes: rowBytes, allocationSize: required, maximumPixelSize: maximumPixelSize) else { return nil }
        } else if let pixels {
            guard ImageDecodeLimits.validPixels(width: pixelWidth, height: pixelHeight, bytesPerPixel: pixelFormat.bytesPerPixel, rowBytes: rowBytes, byteCount: pixels.count, maximumPixelSize: maximumPixelSize) else { return nil }
        }
        self.metadata = metadata; self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight
        self.rowBytes = rowBytes; self.pixelFormat = pixelFormat; self.opaque = opaque
        self.namedColorSpace = namedColorSpace; self.sourceBitsPerComponent = sourceBitsPerComponent
        self.colorSpaceProfile = colorSpaceProfile; self.hasSurface = hasSurface; self.pixels = pixels
    }

    public func matches(options: ImageDecodeRequestOptions) -> Bool {
        guard pixelWidth <= options.maxPixelSize, pixelHeight <= options.maxPixelSize else { return false }
        if let expected = options.displayColorSpaceProfile {
            guard namedColorSpace == nil, colorSpaceProfile == expected, sourceBitsPerComponent == nil else { return false }
        } else if options.preserveSourceColorSpace {
            guard colorSpaceProfile == nil, namedColorSpace != nil else { return false }
            if sourceBitsPerComponent != nil && !options.preserveSourceBitDepth { return false }
        } else {
            guard colorSpaceProfile == nil, namedColorSpace == nil, sourceBitsPerComponent == nil else { return false }
        }
        if let pluginType = options.format.pluginImageType {
            guard metadata.typeIdentifier == pluginType, metadata.frameCount == 1, max(metadata.width, metadata.height) <= ImageDecodeLimits.maximumPluginImageSide else { return false }
        }
        return true
    }
}

public enum ImageDecodeReply: Equatable {
    case busy
    case probe(ImageDecodeProbeMetadata)
    case raster(ImageDecodeRasterReply)

    public func encode(includePixels: Bool = true) -> Data? {
        var writer = ImageDecodeWireWriter(capacity: 128)
        switch self {
        case .busy:
            writer.putByte(1)
            return writer.data
        case let .probe(metadata):
            writer.putByte(2)
            return metadata.encode(into: &writer) ? writer.data : nil
        case let .raster(raster):
            writer.putByte(3)
            guard raster.metadata.encode(into: &writer) else { return nil }
            writer.put(UInt16(raster.pixelWidth)); writer.put(UInt16(raster.pixelHeight))
            writer.put(UInt32(raster.rowBytes)); writer.putByte(raster.pixelFormat.rawValue)
            var flags: UInt8 = 0
            if raster.opaque { flags |= 1 << 0 }
            if raster.hasSurface { flags |= 1 << 1 }
            if raster.namedColorSpace != nil { flags |= 1 << 2 }
            if raster.sourceBitsPerComponent != nil { flags |= 1 << 3 }
            if raster.colorSpaceProfile != nil { flags |= 1 << 4 }
            if raster.pixels != nil { flags |= 1 << 5 }
            writer.putByte(flags)
            if let named = raster.namedColorSpace { writer.putByte(UInt8(named.rawValue)) }
            if let bits = raster.sourceBitsPerComponent { writer.putByte(UInt8(bits)) }
            if let profile = raster.colorSpaceProfile { writer.putBytes(profile) }
            if let pixels = raster.pixels {
                if includePixels {
                    writer.putBytes(pixels)
                } else {
                    writer.put(UInt32(pixels.count))
                }
            }
            return writer.data
        }
    }

    public init?(operation: ImageDecodeOperation, body: Data, externalPixels: Data? = nil, usesExternalPixels: Bool = false) {
        let limit = usesExternalPixels ? (ImageDecodeLimits.maximumColorSpaceBytes + 512 * 1024) : operation.maximumReplyBytes
        guard body.count <= limit else { return nil }
        var reader = ImageDecodeWireReader(body)
        guard let tag = reader.takeByte() else { return nil }
        switch tag {
        case 1:
            guard externalPixels == nil, reader.isAtEnd else { return nil }
            self = .busy
        case 2:
            guard operation == .probe, externalPixels == nil, let metadata = ImageDecodeProbeMetadata(from: &reader), reader.isAtEnd else { return nil }
            self = .probe(metadata)
        case 3:
            guard operation == .decode, let metadata = ImageDecodeProbeMetadata(from: &reader),
                  let rawW = reader.take(UInt16.self), let rawH = reader.take(UInt16.self),
                  let rawRow = reader.take(UInt32.self), let rawFmt = reader.takeByte(),
                  let format = ImageDecodePixelFormat(rawValue: rawFmt),
                  let flags = reader.takeByte(), flags & ~((1 << 6) - 1) == 0 else { return nil }
            var named: ImageDecodeNamedColorSpace?, bits: Int?, profile: Data?, pixels: Data?
            if flags & (1 << 2) != 0 {
                guard let raw = reader.takeByte(), let space = ImageDecodeNamedColorSpace(rawValue: Int(raw)) else { return nil }
                named = space
            }
            if flags & (1 << 3) != 0 {
                guard let raw = reader.takeByte() else { return nil }
                bits = Int(raw)
            }
            if flags & (1 << 4) != 0 {
                guard let data = reader.takeBytes(maximum: ImageDecodeLimits.maximumColorSpaceBytes) else { return nil }
                profile = data
            }
            if flags & (1 << 5) != 0 {
                if usesExternalPixels {
                    guard let rawCount = reader.take(UInt32.self),
                          let data = externalPixels,
                          data.count <= ImageDecodeLimits.maximumOutputBytes,
                          Int(rawCount) == data.count else { return nil }
                    pixels = data
                } else {
                    guard externalPixels == nil,
                          let data = reader.takeBytes(maximum: ImageDecodeLimits.maximumOutputBytes) else { return nil }
                    pixels = data
                }
            } else if externalPixels != nil {
                return nil
            }
            guard reader.isAtEnd,
                  let raster = ImageDecodeRasterReply(metadata: metadata, pixelWidth: Int(rawW), pixelHeight: Int(rawH), rowBytes: Int(rawRow), pixelFormat: format, opaque: flags & (1 << 0) != 0, namedColorSpace: named, sourceBitsPerComponent: bits, colorSpaceProfile: profile, hasSurface: flags & (1 << 1) != 0, pixels: pixels) else { return nil }
            self = .raster(raster)
        default:
            return nil
        }
    }

    public func matches(options: ImageDecodeRequestOptions, inputLength: Int) -> Bool {
        guard options.isValid, inputLength > 0, inputLength <= ImageDecodeLimits.maximumInputBytes else { return false }
        switch self {
        case .busy:
            return true
        case let .probe(metadata):
            guard options.operation == .probe else { return false }
            if let pluginType = options.format.pluginImageType {
                return metadata.typeIdentifier == pluginType && metadata.frameCount == 1 && max(metadata.width, metadata.height) <= ImageDecodeLimits.maximumPluginImageSide
            }
            return true
        case let .raster(raster):
            return options.operation == .decode && raster.matches(options: options)
        }
    }
}

public struct ImageDecodeEnvelope: Equatable {
    public enum Kind: UInt8, Equatable {
        case request = 1
        case reply = 2
        case rejected = 3
        case requestHeader = 4
        case replyHeader = 5
    }

    public static let magic: UInt32 = 0x494D_4443
    public static let currentVersion: UInt8 = 1
    public static let headerBytes = 20

    public let version: UInt8
    public let kind: Kind
    public let operation: ImageDecodeOperation
    public let requestId: UInt64
    public let body: Data

    public init?(version: UInt8 = ImageDecodeEnvelope.currentVersion, kind: Kind, operation: ImageDecodeOperation, requestId: UInt64, body: Data) {
        guard version == Self.currentVersion, Self.acceptsLength(body.count, kind: kind, operation: operation) else { return nil }
        self.version = version; self.kind = kind; self.operation = operation; self.requestId = requestId; self.body = body
    }

    public static func acceptsLength(_ count: Int, kind: Kind, operation: ImageDecodeOperation) -> Bool {
        guard count >= 0 else { return false }
        switch kind {
        case .request: return count <= operation.maximumRequestBytes
        case .requestHeader: return count <= ImageDecodeOperation.maximumOptionsBytes + 4
        case .reply: return count <= operation.maximumReplyBytes
        case .replyHeader: return count <= ImageDecodeLimits.maximumColorSpaceBytes + 512 * 1024
        case .rejected: return count == 0
        }
    }

    public func encode() -> Data {
        var writer = ImageDecodeWireWriter(capacity: Self.headerBytes + body.count)
        writer.put(Self.magic); writer.putByte(version); writer.putByte(kind.rawValue)
        writer.put(operation.rawValue); writer.put(requestId); writer.putBytes(body)
        return writer.data
    }

    public static func decode(_ data: Data) -> ImageDecodeEnvelope? {
        guard data.count >= headerBytes else { return nil }
        var reader = ImageDecodeWireReader(data)
        guard reader.take(UInt32.self) == magic,
              let version = reader.takeByte(), version == currentVersion,
              let rawKind = reader.takeByte(), let kind = Kind(rawValue: rawKind),
              let rawOperation = reader.take(UInt16.self), let operation = ImageDecodeOperation(rawValue: rawOperation),
              let requestId = reader.take(UInt64.self),
              let rawLength = reader.take(UInt32.self) else { return nil }
        let length = Int(rawLength)
        guard acceptsLength(length, kind: kind, operation: operation), reader.remaining == length else { return nil }
        return ImageDecodeEnvelope(version: version, kind: kind, operation: operation, requestId: requestId, body: Data(data[reader.offset ..< data.endIndex]))
    }
}

public enum ImageDecodeWire {
    public static func encodeRequest(_ request: ImageDecodeRequest, id: UInt64 = 1) -> Data? {
        guard let (operation, body) = request.encode(),
              let envelope = ImageDecodeEnvelope(kind: .request, operation: operation, requestId: id, body: body) else { return nil }
        return envelope.encode()
    }

    public static func decodeRequest(_ data: Data) -> (id: UInt64, request: ImageDecodeRequest)? {
        guard let envelope = ImageDecodeEnvelope.decode(data), envelope.kind == .request,
              let request = ImageDecodeRequest(envelope.operation, body: envelope.body) else { return nil }
        return (envelope.requestId, request)
    }

    public static func encodeRequestHeader(_ options: ImageDecodeRequestOptions, inputLength: Int, id: UInt64 = 1) -> Data? {
        guard options.isValid, inputLength > 0, inputLength <= ImageDecodeLimits.maximumInputBytes else { return nil }
        var writer = ImageDecodeWireWriter(capacity: 64 + options.slotBytes)
        options.encode(into: &writer)
        writer.put(UInt32(inputLength))
        return ImageDecodeEnvelope(kind: .requestHeader, operation: options.operation, requestId: id, body: writer.data)?.encode()
    }

    public static func decodeRequestHeader(_ header: Data, inputLength: Int) -> (id: UInt64, options: ImageDecodeRequestOptions)? {
        guard inputLength > 0, inputLength <= ImageDecodeLimits.maximumInputBytes,
              let envelope = ImageDecodeEnvelope.decode(header), envelope.kind == .requestHeader else { return nil }
        var reader = ImageDecodeWireReader(envelope.body)
        guard let options = ImageDecodeRequestOptions(from: &reader),
              options.operation == envelope.operation,
              let declaredLength = reader.take(UInt32.self),
              Int(declaredLength) == inputLength,
              reader.isAtEnd else { return nil }
        return (envelope.requestId, options)
    }

    public static func encodeReply(_ reply: ImageDecodeReply, operation: ImageDecodeOperation, id: UInt64 = 1) -> Data? {
        guard let body = reply.encode(includePixels: true),
              let envelope = ImageDecodeEnvelope(kind: .reply, operation: operation, requestId: id, body: body) else { return nil }
        return envelope.encode()
    }

    public static func encodeReplyHeader(_ reply: ImageDecodeReply, operation: ImageDecodeOperation, id: UInt64 = 1) -> (header: Data, pixels: Data?)? {
        guard let body = reply.encode(includePixels: false),
              let envelope = ImageDecodeEnvelope(kind: .replyHeader, operation: operation, requestId: id, body: body) else { return nil }
        if case let .raster(raster) = reply {
            return (envelope.encode(), raster.pixels)
        }
        return (envelope.encode(), nil)
    }

    public static func encodeRejected(operation: ImageDecodeOperation, id: UInt64 = 1) -> Data {
        var writer = ImageDecodeWireWriter(capacity: ImageDecodeEnvelope.headerBytes)
        writer.put(ImageDecodeEnvelope.magic); writer.putByte(ImageDecodeEnvelope.currentVersion)
        writer.putByte(ImageDecodeEnvelope.Kind.rejected.rawValue); writer.put(operation.rawValue)
        writer.put(id); writer.put(UInt32(0))
        return writer.data
    }

    public static func decodeReplyHeader(_ header: Data, pixels: Data?, for options: ImageDecodeRequestOptions, inputLength: Int, id: UInt64 = 1) -> ImageDecodeReply? {
        guard let envelope = ImageDecodeEnvelope.decode(header),
              envelope.kind == .replyHeader,
              envelope.requestId == id,
              envelope.operation == options.operation,
              let reply = ImageDecodeReply(operation: envelope.operation, body: envelope.body, externalPixels: pixels, usesExternalPixels: true),
              reply.matches(options: options, inputLength: inputLength) else { return nil }
        return reply
    }

    public static func decodeReply(_ data: Data, for options: ImageDecodeRequestOptions, inputLength: Int, id: UInt64 = 1) -> ImageDecodeReply? {
        guard let envelope = ImageDecodeEnvelope.decode(data),
              envelope.kind == .reply,
              envelope.requestId == id,
              envelope.operation == options.operation,
              let reply = ImageDecodeReply(operation: envelope.operation, body: envelope.body),
              reply.matches(options: options, inputLength: inputLength) else { return nil }
        return reply
    }

    public static func decodeReply(_ data: Data, for request: ImageDecodeRequest, id: UInt64 = 1) -> ImageDecodeReply? {
        decodeReply(data, for: request.options, inputLength: request.data.count, id: id)
    }
}
