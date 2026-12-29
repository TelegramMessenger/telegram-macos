import Foundation
import PlatformServices
import TelegramRust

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

    private var byteLimits: (request: Int, reply: Int) {
        switch self {
        case .decodePayload: return (5 + WidgetRenderLimits.maxPayloadBytes, 4 + WidgetRenderLimits.maxPayloadBytes)
        case .input: return (62, 0)
        }
    }
    public var maximumRequestBytes: Int { byteLimits.request }
    public var maximumReplyBytes: Int { byteLimits.reply }
}

public enum WidgetRenderReply: Equatable {
    case payload(String)

    public func encode() -> Data? {
        switch self {
        case let .payload(html):
            let count = html.utf8.count
            guard count >= 1, count <= WidgetRenderLimits.maxPayloadBytes else { return nil }
            return IsolatedWriter.write(capacity: 4 + count) { $0.put(html) }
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
            return (.decodePayload, IsolatedWriter.write(capacity: 5 + payload.count) {
                $0.put(gzipOnly)
                $0.put(payload)
            })
        case let .input(event):
            return (.input, IsolatedWriter.write(capacity: 62) {
                $0.put(event.kind.wireTag)
                $0.put(event.precise)
                $0.put(event.x)
                $0.put(event.y)
                $0.put(Int32(event.clickCount))
                $0.put(UInt64(event.modifiers))
                $0.put(event.deltaX)
                $0.put(event.deltaY)
                $0.put(UInt64(event.phase))
                $0.put(UInt64(event.momentumPhase))
            })
        }
    }

    public init?(_ operation: WidgetRenderOperation, body: Data) {
        guard body.count <= operation.maximumRequestBytes,
              let request = IsolatedReader.read(body, { reader -> WidgetRenderRequest in
                  switch operation {
                  case .decodePayload:
                      let gzipOnly = try reader.bool()
                      return .decodePayload(payload: try reader.bytes(maximum: WidgetRenderLimits.maxPayloadBytes), gzipOnly: gzipOnly)
                  case .input:
                      guard let kind = WidgetRemoteInput.Kind(wireTag: try reader.integer()) else { throw IsolatedFailureCode.malformedInput }
                      let precise = try reader.bool(), x = try reader.double(), y = try reader.double()
                      let clicks = Int(try reader.integer(Int32.self))
                      guard let modifiers = UInt(exactly: try reader.integer(UInt64.self)) else { throw IsolatedFailureCode.malformedInput }
                      let deltaX = try reader.double(), deltaY = try reader.double()
                      guard let phase = UInt(exactly: try reader.integer(UInt64.self)),
                            let momentum = UInt(exactly: try reader.integer(UInt64.self)) else { throw IsolatedFailureCode.malformedInput }
                      return .input(WidgetRemoteInput(kind: kind, x: x, y: y, clickCount: clicks, modifiers: modifiers, deltaX: deltaX, deltaY: deltaY, precise: precise, phase: phase, momentumPhase: momentum))
                  }
              }), request.isValid else { return nil }
        self = request
    }

    static func validatesPayload(_ body: Data) -> Bool {
        guard (5...WidgetRenderOperation.decodePayload.maximumRequestBytes).contains(body.count) else { return false }
        let i = body.startIndex
        let header = (UInt64(body.count) << 40) | (UInt64(body[i]) << 32) | (UInt64(body[i+1]) << 24) | (UInt64(body[i+2]) << 16) | (UInt64(body[i+3]) << 8) | UInt64(body[i+4])
        var unused: UInt8 = 0
        return telegram_widget_payload_header(header, [UInt8](), 0, &unused, 0) == TELEGRAM_RUST_DONE
    }

    static func decodePayloadReply(_ body: Data) -> WidgetRenderReply? {
        guard body.count <= WidgetRenderOperation.decodePayload.maximumReplyBytes else { return nil }
        return IsolatedReader.read(body) { reader in
            let html = try reader.string(maximum: WidgetRenderLimits.maxPayloadBytes)
            try reader.check(!html.isEmpty)
            return .payload(html)
        }
    }

    public func decodeReply(_ body: Data) -> WidgetRenderReply? {
        guard isValid, operation == .decodePayload else { return nil }
        return Self.decodePayloadReply(body)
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
