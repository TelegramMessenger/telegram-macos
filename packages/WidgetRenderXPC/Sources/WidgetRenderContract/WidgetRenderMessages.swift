import Foundation

private struct WidgetWireWriter {
    var data: Data

    init(capacity: Int = 64) {
        data = Data(capacity: capacity)
    }

    mutating func putByte(_ value: UInt8) {
        data.append(value)
    }

    mutating func putFlag(_ value: Bool) {
        data.append(value ? 1 : 0)
    }

    mutating func put<T: FixedWidthInteger>(_ value: T) {
        for shift in stride(from: T.bitWidth - 8, through: 0, by: -8) {
            data.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }

    mutating func putDouble(_ value: Double) {
        put(value.bitPattern)
    }

    mutating func putBytes(_ value: Data) {
        put(UInt32(value.count))
        data.append(value)
    }

    mutating func putString(_ value: String) {
        putBytes(Data(value.utf8))
    }
}

private struct WidgetWireReader {
    let data: Data
    private(set) var offset: Int

    init(_ data: Data) {
        self.data = data
        offset = data.startIndex
    }

    var remaining: Int {
        return data.endIndex - offset
    }

    var isAtEnd: Bool {
        return offset == data.endIndex
    }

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
        return take(UInt64.self).map(Double.init(bitPattern:))
    }

    mutating func takeBytes(maximum: Int) -> Data? {
        guard let rawCount = take(UInt32.self) else { return nil }
        let count = Int(rawCount)
        guard count <= maximum, count <= remaining else { return nil }
        let slice = Data(data[offset ..< offset + count])
        offset += count
        return slice
    }

    mutating func takeString(maximum: Int) -> String? {
        guard let bytes = takeBytes(maximum: maximum) else { return nil }
        return String(data: bytes, encoding: .utf8)
    }
}

private extension WidgetRemoteInput.Kind {
    var wireTag: UInt8 {
        switch self {
        case .down: return 1
        case .drag: return 2
        case .up: return 3
        case .move: return 4
        case .exit: return 5
        case .scroll: return 6
        }
    }

    init?(wireTag: UInt8) {
        switch wireTag {
        case 1: self = .down
        case 2: self = .drag
        case 3: self = .up
        case 4: self = .move
        case 5: self = .exit
        case 6: self = .scroll
        default: return nil
        }
    }
}

public enum WidgetRenderOperation: UInt16, Equatable, CaseIterable {
    case decodePayload = 1
    case input = 4

    public var maximumRequestBytes: Int {
        switch self {
        case .decodePayload: return 5 + WidgetRenderLimits.maxPayloadBytes
        case .input: return 62
        }
    }

    public var maximumReplyBytes: Int {
        switch self {
        case .decodePayload: return 4 + WidgetRenderLimits.maxPayloadBytes
        case .input: return 0
        }
    }
}

public enum WidgetRenderReply: Equatable {
    case payload(String)

    public func encode() -> Data? {
        switch self {
        case let .payload(html):
            let count = html.utf8.count
            guard count >= 1, count <= WidgetRenderLimits.maxPayloadBytes else { return nil }
            var writer = WidgetWireWriter(capacity: 4 + count)
            writer.putString(html)
            return writer.data
        }
    }
}

public enum WidgetRenderRequest: Equatable {
    case decodePayload(payload: Data, gzipOnly: Bool)
    case input(WidgetRemoteInput)

    public var operation: WidgetRenderOperation {
        switch self {
        case .decodePayload: return .decodePayload
        case .input: return .input
        }
    }

    public var isValid: Bool {
        switch self {
        case let .decodePayload(payload, _):
            return !payload.isEmpty && payload.count <= WidgetRenderLimits.maxPayloadBytes
        case let .input(event):
            return event.isValid
        }
    }

    public func encode() -> (operation: WidgetRenderOperation, body: Data)? {
        guard isValid else { return nil }
        switch self {
        case let .decodePayload(payload, gzipOnly):
            var writer = WidgetWireWriter(capacity: 5 + payload.count)
            writer.putFlag(gzipOnly)
            writer.putBytes(payload)
            return (.decodePayload, writer.data)
        case let .input(event):
            var writer = WidgetWireWriter(capacity: 62)
            writer.putByte(event.kind.wireTag)
            writer.putFlag(event.precise)
            writer.putDouble(event.x)
            writer.putDouble(event.y)
            writer.put(Int32(event.clickCount))
            writer.put(UInt64(event.modifiers))
            writer.putDouble(event.deltaX)
            writer.putDouble(event.deltaY)
            writer.put(UInt64(event.phase))
            writer.put(UInt64(event.momentumPhase))
            return (.input, writer.data)
        }
    }

    public init?(_ operation: WidgetRenderOperation, body: Data) {
        guard body.count <= operation.maximumRequestBytes else { return nil }
        var reader = WidgetWireReader(body)
        switch operation {
        case .decodePayload:
            guard let gzipOnly = reader.takeFlag(),
                  let payload = reader.takeBytes(maximum: WidgetRenderLimits.maxPayloadBytes),
                  reader.isAtEnd else { return nil }
            self = .decodePayload(payload: payload, gzipOnly: gzipOnly)
        case .input:
            guard let rawKind = reader.takeByte(),
                  let kind = WidgetRemoteInput.Kind(wireTag: rawKind),
                  let precise = reader.takeFlag(),
                  let x = reader.takeDouble(),
                  let y = reader.takeDouble(),
                  let clicks = reader.take(Int32.self),
                  let rawModifiers = reader.take(UInt64.self),
                  let modifiers = UInt(exactly: rawModifiers),
                  let deltaX = reader.takeDouble(),
                  let deltaY = reader.takeDouble(),
                  let rawPhase = reader.take(UInt64.self),
                  let phase = UInt(exactly: rawPhase),
                  let rawMomentum = reader.take(UInt64.self),
                  let momentum = UInt(exactly: rawMomentum),
                  reader.isAtEnd else { return nil }
            self = .input(WidgetRemoteInput(kind: kind, x: x, y: y, clickCount: Int(clicks), modifiers: modifiers, deltaX: deltaX, deltaY: deltaY, precise: precise, phase: phase, momentumPhase: momentum))
        }
        guard isValid else { return nil }
    }

    public func decodeReply(_ body: Data) -> WidgetRenderReply? {
        guard isValid, body.count <= operation.maximumReplyBytes else { return nil }
        var reader = WidgetWireReader(body)
        switch self {
        case .decodePayload:
            guard let html = reader.takeString(maximum: WidgetRenderLimits.maxPayloadBytes),
                  reader.isAtEnd, !html.isEmpty, html.utf8.count <= WidgetRenderLimits.maxPayloadBytes else {
                return nil
            }
            return .payload(html)
        case .input:
            return nil
        }
    }

    public func acceptsReply(_ body: Data) -> Bool {
        return decodeReply(body) != nil
    }
}

public enum WidgetRenderWire {
    public static func encodeInput(_ input: WidgetRemoteInput) -> Data? { WidgetRenderRequest.input(input).encode()?.body }

    public static func decodeInput(_ data: Data) -> WidgetRemoteInput? {
        guard case let .input(input)? = WidgetRenderRequest(.input, body: data) else { return nil }
        return input
    }
}

public struct WidgetClientFrames: Equatable {
    private struct SlotBuffer: Equatable {
        let pixelWidth: Int
        let pixelHeight: Int
    }

    private var slots: [Int: SlotBuffer] = [:]
    public private(set) var lastFrameNumber = 0
    public private(set) var displayedSlot: Int?

    public init() {}

    public mutating func resetSlots() {
        slots.removeAll()
        displayedSlot = nil
    }

    @discardableResult
    public mutating func registerSlot(_ slot: Int, pixelWidth: Int, pixelHeight: Int, bytesPerRow: Int, allocationBytes: Int) -> Bool {
        guard WidgetRenderLimits.accepts(slot: slot),
              WidgetSurfaceLayout.acceptable(width: pixelWidth, height: pixelHeight, stride: bytesPerRow, allocation: allocationBytes) else {
            return false
        }
        slots[slot] = SlotBuffer(pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        return true
    }

    public mutating func acceptFrame(number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int) -> WidgetFrameGeometry? {
        guard number > lastFrameNumber, sizes >= 0, width <= WidgetRenderLimits.maxWidth,
              let owned = slots[slot],
              let geometry = WidgetFrameGeometry(width: width, height: height, top: top, pixelWidth: owned.pixelWidth, pixelHeight: owned.pixelHeight) else {
            return nil
        }
        lastFrameNumber = number
        displayedSlot = slot
        return geometry
    }
}
