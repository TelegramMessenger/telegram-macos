import Foundation
import ImageDecodeValidation
import PlatformServices
import TelegramRust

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
        guard let (head, attachments) = ImageDecodeAttachments.read(message), (66 ... 6_328_666).contains(head.count) else { return nil }
        let base = head.startIndex, small = head.count <= 4096
        let carrier = UInt64(attachments.count ?? 0) << 9 | (attachments.surface == nil ? 0 : 0x100)
        var packet = TelegramImageWireReplyPacket(), raw = small ? Array(head) : []
        if !small {
            let prefix = Array(head.prefix(323))
            var span: (UInt64, UInt64) = (0, 0)
            guard telegram_image_wire_decode_reply(carrier | 1, prefix, prefix.count, &span, 16) == TELEGRAM_RUST_DONE,
                  span.0 <= UInt64(prefix.count), span.1 <= UInt64(head.count) - span.0 else { return nil }
            raw = Array(prefix[0 ..< Int(span.0)]) + head[base + Int(span.0 + span.1) ..< head.endIndex]
        }
        guard telegram_image_wire_decode_reply(carrier | (small ? 0 : 2), raw, raw.count, &packet, MemoryLayout<TelegramImageWireReplyPacket>.size) == TELEGRAM_RUST_DONE else { return nil }
        let h = packet.header, nodeCount = Int(h.property_node_count)
        defer { if h.property_handle != 0 { _ = loom_bridge_free(h.property_handle) } }
        (width, height, count, orientation) = (Int(h.width), Int(h.height), Int(h.count), Int(h.orientation))
        (pixelWidth, pixelHeight, rowBytes, opaque) = (Int(h.pixel_width), Int(h.pixel_height), Int(h.row_bytes), h.opaque != 0)
        let utf8: (UInt64, UInt32) -> String = { String(decoding: head[base + Int($0) ..< base + Int($0) + Int($1)], as: UTF8.self) }
        type = h.has_type != 0 ? utf8(h.type_offset, UInt32(h.type_length)) : nil
        colorSpace = h.has_color_space != 0 ? head.subdata(in: base + Int(h.color_space_offset) ..< base + Int(h.color_space_offset + h.color_space_length)) : nil
        (namedColorSpace, sourceBitsPerComponent) = (h.has_named_color_space != 0 ? Int(h.named_color_space) : nil, h.has_source_bits_per_component != 0 ? Int(h.source_bits_per_component) : nil)
        if nodeCount > 1 {
            let p = packet.inline_nodes
            var nodes: [TelegramImageWireProperty] = nodeCount <= 16
                ? [p.0, p.1, p.2, p.3, p.4, p.5, p.6, p.7, p.8, p.9, p.10, p.11, p.12, p.13, p.14, p.15]
                : .init(repeating: .init(), count: nodeCount)
            var cursor = 0
            func build() throws -> Any {
                let node = nodes[cursor]
                cursor += 1
                switch UInt8(truncatingIfNeeded: node.kind) {
                case PropertyTag.bool: return NSNumber(value: node.value != 0)
                case PropertyTag.integer: return NSNumber(value: Int64(bitPattern: node.value))
                case PropertyTag.double: return NSNumber(value: Double(bitPattern: node.value))
                case PropertyTag.string: return utf8(node.value, node.value_length)
                case PropertyTag.dictionary:
                    let pairs = try (0 ..< Int(node.value_length)).map { _ in (utf8(UInt64(nodes[cursor].key_offset), nodes[cursor].key_length), try build()) }
                    let result = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
                    guard result.count == pairs.count else { throw IsolatedFailureCode.malformedInput }
                    return result
                default: return try (0 ..< Int(node.value_length)).map { _ in try build() }
                }
            }
            guard nodeCount <= 16 || telegram_image_wire_take_reply_properties(h.property_handle, [] as [UInt8], 0, &nodes, nodeCount * MemoryLayout<TelegramImageWireProperty>.size) == TELEGRAM_RUST_DONE,
                  let decoded = (try? build()) as? [String: Any] else { return nil }
            properties = decoded
        }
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
