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
    case setSize = 2
    case setViewport = 3
    case input = 4
    case renderFrame = 5
    case acknowledge = 6

    public var maximumRequestBytes: Int {
        switch self {
        case .decodePayload: return 5 + WidgetRenderLimits.maxPayloadBytes
        case .setSize: return 24
        case .setViewport: return 16
        case .input: return 62
        case .renderFrame: return 4
        case .acknowledge: return 8
        }
    }

    public var maximumReplyBytes: Int {
        switch self {
        case .decodePayload: return 4 + WidgetRenderLimits.maxPayloadBytes
        case .setSize, .setViewport: return 12
        case .input, .acknowledge: return 0
        case .renderFrame: return WidgetRenderFrame.headerBytes + WidgetSurfaceLayout.maximumBytes
        }
    }
}

public struct WidgetRenderFrame: Equatable {
    public static let headerBytes = 64

    public let number: Int
    public let slot: Int
    public let width: Double
    public let height: Double
    public let top: Double
    public let scale: Double
    public let sizes: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let bytesPerRow: Int
    public let pixels: Data

    public init?(number: Int, slot: Int, width: Double, height: Double, top: Double, scale: Double, sizes: Int, pixelWidth: Int, pixelHeight: Int, bytesPerRow: Int, pixels: Data) {
        guard number > 0, Int64(exactly: number) != nil,
              WidgetRenderLimits.accepts(slot: slot),
              sizes >= 0, Int32(exactly: sizes) != nil,
              Int32(exactly: pixelWidth) != nil,
              Int32(exactly: pixelHeight) != nil,
              Int32(exactly: bytesPerRow) != nil,
              width.isFinite, width >= 1, width <= WidgetRenderLimits.maxWidth,
              scale.isFinite, scale >= 1, scale <= 4,
              WidgetSurfaceLayout.pixelSize(width: width, height: 1, scale: scale)?.width == pixelWidth,
              WidgetSurfaceLayout.acceptable(width: pixelWidth, height: pixelHeight, stride: bytesPerRow, allocation: pixels.count),
              WidgetFrameGeometry(width: width, height: height, top: top, pixelWidth: pixelWidth, pixelHeight: pixelHeight) != nil else {
            return nil
        }
        self.number = number
        self.slot = slot
        self.width = width
        self.height = height
        self.top = top
        self.scale = scale
        self.sizes = sizes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }

    public func encode() -> Data {
        var writer = WidgetWireWriter(capacity: Self.headerBytes + pixels.count)
        writer.put(Int64(number))
        writer.put(Int32(slot))
        writer.putDouble(width)
        writer.putDouble(height)
        writer.putDouble(top)
        writer.putDouble(scale)
        writer.put(Int32(sizes))
        writer.put(Int32(pixelWidth))
        writer.put(Int32(pixelHeight))
        writer.put(Int32(bytesPerRow))
        writer.putBytes(pixels)
        return writer.data
    }

    public init?(_ body: Data) {
        guard body.count >= Self.headerBytes, body.count <= Self.headerBytes + WidgetSurfaceLayout.maximumBytes else { return nil }
        var reader = WidgetWireReader(body)
        guard let rawNumber = reader.take(Int64.self), let number = Int(exactly: rawNumber),
              let rawSlot = reader.take(Int32.self),
              let width = reader.takeDouble(),
              let height = reader.takeDouble(),
              let top = reader.takeDouble(),
              let scale = reader.takeDouble(),
              let rawSizes = reader.take(Int32.self),
              let rawPixelWidth = reader.take(Int32.self),
              let rawPixelHeight = reader.take(Int32.self),
              let rawBytesPerRow = reader.take(Int32.self),
              let pixels = reader.takeBytes(maximum: WidgetSurfaceLayout.maximumBytes),
              reader.isAtEnd else {
            return nil
        }
        self.init(number: number, slot: Int(rawSlot), width: width, height: height, top: top, scale: scale, sizes: Int(rawSizes), pixelWidth: Int(rawPixelWidth), pixelHeight: Int(rawPixelHeight), bytesPerRow: Int(rawBytesPerRow), pixels: pixels)
    }
}

public enum WidgetRenderReply: Equatable {
    case acknowledged
    case payload(String)
    case canvas(pixelWidth: Int, pixelHeight: Int, slots: Int)
    case frame(WidgetRenderFrame)

    public func encode() -> Data? {
        switch self {
        case .acknowledged:
            return Data()
        case let .payload(html):
            let count = html.utf8.count
            guard count >= 1, count <= WidgetRenderLimits.maxPayloadBytes else { return nil }
            var writer = WidgetWireWriter(capacity: 4 + count)
            writer.putString(html)
            return writer.data
        case let .canvas(pixelWidth, pixelHeight, slots):
            guard slots >= 1, slots <= WidgetRenderLimits.slots,
                  let wide = Int32(exactly: pixelWidth),
                  let high = Int32(exactly: pixelHeight),
                  WidgetSurfaceLayout.acceptable(width: pixelWidth, height: pixelHeight) else {
                return nil
            }
            var writer = WidgetWireWriter(capacity: 12)
            writer.put(wide)
            writer.put(high)
            writer.put(Int32(slots))
            return writer.data
        case let .frame(frame):
            return frame.encode()
        }
    }
}

public enum WidgetRenderRequest: Equatable {
    case decodePayload(payload: Data, gzipOnly: Bool)
    case setSize(width: Double, height: Double, scale: Double)
    case setViewport(top: Double, height: Double)
    case input(WidgetRemoteInput)
    case renderFrame(sizes: Int)
    case acknowledge(frame: Int)

    public var operation: WidgetRenderOperation {
        switch self {
        case .decodePayload: return .decodePayload
        case .setSize: return .setSize
        case .setViewport: return .setViewport
        case .input: return .input
        case .renderFrame: return .renderFrame
        case .acknowledge: return .acknowledge
        }
    }

    public var isValid: Bool {
        switch self {
        case let .decodePayload(payload, _):
            return !payload.isEmpty && payload.count <= WidgetRenderLimits.maxPayloadBytes
        case let .setSize(width, height, scale):
            return WidgetRenderLimits.acceptsSize(width: width, height: height, scale: scale)
        case let .setViewport(top, height):
            return WidgetRenderLimits.acceptsViewport(top: top, height: height)
        case let .input(event):
            return event.isValid
        case let .renderFrame(sizes):
            return sizes >= 0 && Int32(exactly: sizes) != nil
        case let .acknowledge(frame):
            return frame > 0 && Int64(exactly: frame) != nil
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
        case let .setSize(width, height, scale):
            var writer = WidgetWireWriter(capacity: 24)
            writer.putDouble(width)
            writer.putDouble(height)
            writer.putDouble(scale)
            return (.setSize, writer.data)
        case let .setViewport(top, height):
            var writer = WidgetWireWriter(capacity: 16)
            writer.putDouble(top)
            writer.putDouble(height)
            return (.setViewport, writer.data)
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
        case let .renderFrame(sizes):
            var writer = WidgetWireWriter(capacity: 4)
            writer.put(Int32(sizes))
            return (.renderFrame, writer.data)
        case let .acknowledge(frame):
            var writer = WidgetWireWriter(capacity: 8)
            writer.put(Int64(frame))
            return (.acknowledge, writer.data)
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
        case .setSize:
            guard let width = reader.takeDouble(),
                  let height = reader.takeDouble(),
                  let scale = reader.takeDouble(),
                  reader.isAtEnd else { return nil }
            self = .setSize(width: width, height: height, scale: scale)
        case .setViewport:
            guard let top = reader.takeDouble(),
                  let height = reader.takeDouble(),
                  reader.isAtEnd else { return nil }
            self = .setViewport(top: top, height: height)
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
        case .renderFrame:
            guard let sizes = reader.take(Int32.self), reader.isAtEnd else { return nil }
            self = .renderFrame(sizes: Int(sizes))
        case .acknowledge:
            guard let rawFrame = reader.take(Int64.self), let frame = Int(exactly: rawFrame), reader.isAtEnd else { return nil }
            self = .acknowledge(frame: frame)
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
        case let .setSize(width, _, scale):
            guard let rawWidth = reader.take(Int32.self),
                  let rawHeight = reader.take(Int32.self),
                  let rawSlots = reader.take(Int32.self),
                  reader.isAtEnd else { return nil }
            let pixelWidth = Int(rawWidth), pixelHeight = Int(rawHeight), slots = Int(rawSlots)
            guard slots >= 1, slots <= WidgetRenderLimits.slots,
                  WidgetSurfaceLayout.acceptable(width: pixelWidth, height: pixelHeight),
                  WidgetSurfaceLayout.pixelSize(width: max(1, width), height: 1, scale: scale)?.width == pixelWidth else {
                return nil
            }
            return .canvas(pixelWidth: pixelWidth, pixelHeight: pixelHeight, slots: slots)
        case .setViewport:
            guard let rawWidth = reader.take(Int32.self),
                  let rawHeight = reader.take(Int32.self),
                  let rawSlots = reader.take(Int32.self),
                  reader.isAtEnd else { return nil }
            let pixelWidth = Int(rawWidth), pixelHeight = Int(rawHeight), slots = Int(rawSlots)
            guard slots >= 1, slots <= WidgetRenderLimits.slots,
                  WidgetSurfaceLayout.acceptable(width: pixelWidth, height: pixelHeight) else {
                return nil
            }
            return .canvas(pixelWidth: pixelWidth, pixelHeight: pixelHeight, slots: slots)
        case .input, .acknowledge:
            return reader.isAtEnd ? .acknowledged : nil
        case let .renderFrame(sizes):
            guard let frame = WidgetRenderFrame(body), frame.sizes == sizes else { return nil }
            return .frame(frame)
        }
    }

    public func acceptsReply(_ body: Data) -> Bool {
        return decodeReply(body) != nil
    }
}

public struct WidgetRenderEnvelope: Equatable {
    public enum Kind: UInt8, Equatable {
        case request = 1
        case reply = 2
        case rejected = 3
    }

    public static let magic: UInt32 = 0x5752_5043
    public static let currentVersion: UInt8 = 1
    public static let headerBytes = 20

    public let version: UInt8
    public let kind: Kind
    public let operation: WidgetRenderOperation
    public let requestId: UInt64
    public let body: Data

    public init?(version: UInt8 = WidgetRenderEnvelope.currentVersion, kind: Kind, operation: WidgetRenderOperation, requestId: UInt64, body: Data) {
        guard version == Self.currentVersion, Self.acceptsLength(body.count, kind: kind, operation: operation) else { return nil }
        self.version = version
        self.kind = kind
        self.operation = operation
        self.requestId = requestId
        self.body = body
    }

    public static func acceptsLength(_ count: Int, kind: Kind, operation: WidgetRenderOperation) -> Bool {
        guard count >= 0 else { return false }
        switch kind {
        case .request: return count <= operation.maximumRequestBytes
        case .reply: return count <= operation.maximumReplyBytes
        case .rejected: return count == 0
        }
    }

    public func encode() -> Data {
        var writer = WidgetWireWriter(capacity: Self.headerBytes + body.count)
        writer.put(Self.magic)
        writer.putByte(version)
        writer.putByte(kind.rawValue)
        writer.put(operation.rawValue)
        writer.put(requestId)
        writer.putBytes(body)
        return writer.data
    }

    public static func decode(_ data: Data) -> WidgetRenderEnvelope? {
        guard data.count >= headerBytes else { return nil }
        var reader = WidgetWireReader(data)
        guard reader.take(UInt32.self) == magic,
              let version = reader.takeByte(), version == currentVersion,
              let rawKind = reader.takeByte(), let kind = Kind(rawValue: rawKind),
              let rawOperation = reader.take(UInt16.self), let operation = WidgetRenderOperation(rawValue: rawOperation),
              let requestId = reader.take(UInt64.self),
              let rawLength = reader.take(UInt32.self) else {
            return nil
        }
        let length = Int(rawLength)
        guard acceptsLength(length, kind: kind, operation: operation), reader.remaining == length else { return nil }
        let body = Data(data[reader.offset ..< data.endIndex])
        return WidgetRenderEnvelope(version: version, kind: kind, operation: operation, requestId: requestId, body: body)
    }
}

public enum WidgetRenderWire {
    public static func encodeRequest(_ request: WidgetRenderRequest, id: UInt64 = 1) -> Data? {
        guard let (operation, body) = request.encode(),
              let envelope = WidgetRenderEnvelope(kind: .request, operation: operation, requestId: id, body: body) else {
            return nil
        }
        return envelope.encode()
    }

    public static func decodeRequest(_ data: Data) -> (id: UInt64, request: WidgetRenderRequest)? {
        guard let envelope = WidgetRenderEnvelope.decode(data),
              envelope.kind == .request,
              let request = WidgetRenderRequest(envelope.operation, body: envelope.body) else {
            return nil
        }
        return (envelope.requestId, request)
    }

    public static func encodeReply(_ reply: WidgetRenderReply, operation: WidgetRenderOperation, id: UInt64 = 1) -> Data? {
        guard let body = reply.encode(),
              let envelope = WidgetRenderEnvelope(kind: .reply, operation: operation, requestId: id, body: body) else {
            return nil
        }
        return envelope.encode()
    }

    public static func encodeRejected(operation: WidgetRenderOperation, id: UInt64 = 1) -> Data {
        var writer = WidgetWireWriter(capacity: WidgetRenderEnvelope.headerBytes)
        writer.put(WidgetRenderEnvelope.magic)
        writer.putByte(WidgetRenderEnvelope.currentVersion)
        writer.putByte(WidgetRenderEnvelope.Kind.rejected.rawValue)
        writer.put(operation.rawValue)
        writer.put(id)
        writer.put(UInt32(0))
        return writer.data
    }

    public static func decodeReply(_ data: Data, for request: WidgetRenderRequest, id: UInt64 = 1) -> WidgetRenderReply? {
        guard let envelope = WidgetRenderEnvelope.decode(data),
              envelope.kind == .reply,
              envelope.requestId == id,
              envelope.operation == request.operation else {
            return nil
        }
        return request.decodeReply(envelope.body)
    }

    public static func encodeInput(_ input: WidgetRemoteInput) -> Data? {
        return encodeRequest(.input(input))
    }

    public static func decodeInput(_ data: Data) -> WidgetRemoteInput? {
        guard let (_, request) = decodeRequest(data), case let .input(input) = request else { return nil }
        return input
    }
}

public struct WidgetClientFrames: Equatable {
    private struct SlotBuffer: Equatable {
        let pixelWidth: Int
        let pixelHeight: Int
        let bytesPerRow: Int?
        let allocationBytes: Int?
    }

    private struct CanvasLayout: Equatable {
        let pixelWidth: Int
        let pixelHeight: Int
        var count: Int
    }

    private var slots: [Int: SlotBuffer] = [:]
    private var canvas: CanvasLayout?
    private var outstanding: [Int: Int] = [:]
    public private(set) var lastFrameNumber = 0
    public private(set) var displayedSlot: Int?

    public init() {}

    public var ownedSlotCount: Int {
        return slots.count
    }

    public mutating func resetSlots() {
        slots.removeAll()
        canvas = nil
        outstanding.removeAll()
        displayedSlot = nil
    }

    @discardableResult
    public mutating func registerSlot(_ slot: Int, pixelWidth: Int, pixelHeight: Int, bytesPerRow: Int, allocationBytes: Int) -> Bool {
        guard WidgetRenderLimits.accepts(slot: slot),
              WidgetSurfaceLayout.acceptable(width: pixelWidth, height: pixelHeight, stride: bytesPerRow, allocation: allocationBytes) else {
            return false
        }
        canvas = nil
        slots[slot] = SlotBuffer(pixelWidth: pixelWidth, pixelHeight: pixelHeight, bytesPerRow: bytesPerRow, allocationBytes: allocationBytes)
        return true
    }

    @discardableResult
    public mutating func applyCanvas(pixelWidth: Int, pixelHeight: Int, slots count: Int) -> Bool {
        guard count >= 1, count <= WidgetRenderLimits.slots,
              WidgetSurfaceLayout.acceptable(width: pixelWidth, height: pixelHeight) else {
            return false
        }
        slots.removeAll()
        outstanding.removeAll()
        displayedSlot = nil
        canvas = CanvasLayout(pixelWidth: pixelWidth, pixelHeight: pixelHeight, count: count)
        for index in 0 ..< count {
            slots[index] = SlotBuffer(pixelWidth: pixelWidth, pixelHeight: pixelHeight, bytesPerRow: nil, allocationBytes: nil)
        }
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
        outstanding = outstanding.filter { $0.value > number }
        return geometry
    }

    public mutating func acceptFrame(_ frame: WidgetRenderFrame) -> WidgetFrameGeometry? {
        guard frame.number > lastFrameNumber, frame.sizes >= 0 else { return nil }
        if slots[frame.slot] == nil,
           var activeCanvas = canvas,
           frame.slot == activeCanvas.count,
           activeCanvas.count < WidgetRenderLimits.slots,
           allCanvasSlotsBusy(count: activeCanvas.count) {
            activeCanvas.count += 1
            canvas = activeCanvas
            slots[frame.slot] = SlotBuffer(pixelWidth: activeCanvas.pixelWidth, pixelHeight: activeCanvas.pixelHeight, bytesPerRow: nil, allocationBytes: nil)
        }
        guard let owned = slots[frame.slot],
              owned.pixelWidth == frame.pixelWidth,
              owned.pixelHeight == frame.pixelHeight,
              owned.bytesPerRow == nil || owned.bytesPerRow == frame.bytesPerRow,
              owned.allocationBytes == nil || owned.allocationBytes == frame.pixels.count,
              WidgetSurfaceLayout.acceptable(width: frame.pixelWidth, height: frame.pixelHeight, stride: frame.bytesPerRow, allocation: frame.pixels.count),
              let geometry = WidgetFrameGeometry(width: frame.width, height: frame.height, top: frame.top, pixelWidth: frame.pixelWidth, pixelHeight: frame.pixelHeight) else {
            return nil
        }
        lastFrameNumber = frame.number
        outstanding[frame.slot] = frame.number
        return geometry
    }

    @discardableResult
    public mutating func markDisplayed(frame number: Int) -> Bool {
        guard let (slot, _) = outstanding.first(where: { $0.value == number }) else {
            return false
        }
        displayedSlot = slot
        outstanding = outstanding.filter { $0.value > number }
        return true
    }

    private func allCanvasSlotsBusy(count: Int) -> Bool {
        for index in 0 ..< count {
            if index != displayedSlot && outstanding[index] == nil {
                return false
            }
        }
        return true
    }
}
