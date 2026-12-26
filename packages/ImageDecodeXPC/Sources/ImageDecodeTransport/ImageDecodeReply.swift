import Foundation
import ImageDecodeValidation
import PlatformServices

public struct ImageDecodeReply {
    public var width: Int
    public var height: Int
    public var count = 1
    public var orientation = 1
    public var type: String?
    public var properties: [String: Any] = [:]
    public var pixelWidth = 0
    public var pixelHeight = 0
    public var rowBytes = 0
    public var opaque = false
    public var colorSpace: Data?
    public var namedColorSpace: Int?
    public var sourceBitsPerComponent: Int?
    public var pixels: Data?
    var attachments = ImageDecodeAttachments()

    public init(width: Int, height: Int, count: Int = 1, orientation: Int = 1, type: String? = nil, properties: [String: Any] = [:]) {
        self.width = width
        self.height = height
        self.count = count
        self.orientation = min(8, max(1, orientation))
        self.type = type
        self.properties = properties
    }

    public static func described(type: String?, width: Int, height: Int, count: Int = 1, orientation: Int = 1) -> Self {
        let orientation = min(8, max(1, orientation))
        return Self(width: width, height: height, count: count, orientation: orientation, type: type,
                    properties: ["PixelWidth": NSNumber(value: width), "PixelHeight": NSNumber(value: height), "Orientation": NSNumber(value: orientation)])
    }

    public func withPixels(_ pixels: Data, width: Int, height: Int, rowBytes: Int? = nil, opaque: Bool = false, preserveSourceColorSpace: Bool = false) -> Self {
        var reply = self
        (reply.pixelWidth, reply.pixelHeight, reply.rowBytes) = (width, height, rowBytes ?? width * 4)
        reply.pixels = pixels
        reply.opaque = opaque
        reply.namedColorSpace = preserveSourceColorSpace ? ImageDecodeNamedColorSpace.sRGB.rawValue : nil
        return reply
    }

    public static func swapRedAndBlue(_ pixels: Data) -> Data {
        var bytes = [UInt8](pixels)
        for index in stride(from: 0, to: bytes.count - bytes.count % 4, by: 4) { bytes.swapAt(index, index + 2) }
        return Data(bytes)
    }

    public init?(_ message: IsolatedMessage) {
        guard let (head, attachments) = ImageDecodeAttachments.read(message),
              let reply = IsolatedReader.read(head, { try ImageDecodeReply(&$0) }) else { return nil }
        self = reply
        self.attachments = attachments
    }

    var pixelCount: Int? { pixels?.count ?? attachments.count }
    func copyPixels() -> Data? { pixels ?? attachments.copyPixels() }

    public var message: IsolatedMessage {
        var head = IsolatedWriter()
        for value in [width, height, count, orientation, pixelWidth, pixelHeight, rowBytes] { head.put(Int64(value)) }
        head.put(opaque)
        head.put(type) { $0.put($1) }
        head.put(colorSpace) { $0.put($1) }
        for value in [namedColorSpace, sourceBitsPerComponent] { head.put(value) { $0.put(Int64($1)) } }
        head.put(property: properties)
        return attachments.message(head: head.data, pixels: pixels)
    }

    private init(_ reader: inout IsolatedReader) throws {
        func integer() throws -> Int { Int(try reader.integer(Int64.self)) }
        width = try integer()
        height = try integer()
        count = try integer()
        orientation = try integer()
        pixelWidth = try integer()
        pixelHeight = try integer()
        rowBytes = try integer()
        opaque = try reader.bool()
        type = try reader.optional { try $0.string(maximum: 256) }
        colorSpace = try reader.optional { try $0.bytes(maximum: ImageDecodeLimits.maximumColorSpaceBytes) }
        namedColorSpace = try reader.optional { Int(try $0.integer(Int64.self)) }
        sourceBitsPerComponent = try reader.optional { Int(try $0.integer(Int64.self)) }
        var nodes = ImageDecodeLimits.maximumPropertyNodes + 1
        guard let properties = try reader.property(depth: 0, nodes: &nodes) as? [String: Any] else { throw IsolatedFailureCode.malformedInput }
        self.properties = properties
    }

    func answers(_ request: ImageDecodeRequest) -> Bool {
        if let type = request.options.format.pluginImageType {
            guard self.type == type, count == 1, max(width, height) <= ImageDecodeLimits.maximumPluginImageSide else { return false }
        }
        return ImageDecodeLayout(self, options: request.options, profile: request.profile, expectsPixels: request.options.expectsPixels) != nil
    }
}

private extension NSNumber {
    #if canImport(CoreGraphics)
    var isBoolean: Bool { CFGetTypeID(self) == CFBooleanGetTypeID() }
    var isFloatingPoint: Bool { CFNumberIsFloatType(self) }
    #else
    private var encoding: String { String(cString: objCType) }
    var isBoolean: Bool { ["c", "B"].contains(encoding) }
    var isFloatingPoint: Bool { ["f", "d"].contains(encoding) }
    #endif
}

private enum PropertyTag {
    static let bool: UInt8 = 0, integer: UInt8 = 1, double: UInt8 = 2, string: UInt8 = 3, dictionary: UInt8 = 4, array: UInt8 = 5
}

extension IsolatedWriter {
    mutating func put(property value: Any) {
        if let string = value as? String {
            put(PropertyTag.string)
            put(string)
        } else if let number = value as? NSNumber {
            if number.isBoolean {
                put(PropertyTag.bool)
                put(number.boolValue)
            } else if number.isFloatingPoint || number.doubleValue >= 0x1p63 {
                put(PropertyTag.double)
                put(number.doubleValue)
            } else {
                put(PropertyTag.integer)
                put(number.int64Value)
            }
        } else if let fields = value as? [String: Any] {
            put(PropertyTag.dictionary)
            put(Array(fields)) { writer, field in
                writer.put(field.key)
                writer.put(property: field.value)
            }
        } else {
            put(PropertyTag.array)
            put(value as? [Any] ?? []) { $0.put(property: $1) }
        }
    }
}

extension IsolatedReader {
    mutating func property(depth: Int, nodes: inout Int) throws -> Any {
        nodes -= 1
        try check(nodes >= 0 && depth <= ImageDecodeLimits.maximumPropertyDepth)
        switch try integer(UInt8.self) {
        case PropertyTag.bool: return NSNumber(value: try bool())
        case PropertyTag.integer: return NSNumber(value: try integer(Int64.self))
        case PropertyTag.double: return NSNumber(value: try double())
        case PropertyTag.string: return try string(maximum: 1024)
        case PropertyTag.dictionary:
            let fields = try array(maximum: 128) { reader in (try reader.string(maximum: 256), try reader.property(depth: depth + 1, nodes: &nodes)) }
            let result = Dictionary(fields, uniquingKeysWith: { first, _ in first })
            try check(result.count == fields.count)
            return result
        case PropertyTag.array: return try array(maximum: 256) { try $0.property(depth: depth + 1, nodes: &nodes) }
        default: throw IsolatedFailureCode.malformedInput
        }
    }
}
