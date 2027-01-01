import Foundation
import PlatformServices
import TelegramRust

private extension WidgetRemoteInput.Kind {
    var wireTag: UInt8 { [.down: 1, .drag: 2, .up: 3, .move: 4, .exit: 5, .scroll: 6][self]! }
    init?(wireTag: UInt8) {
        let all: [Self] = [.down, .drag, .up, .move, .exit, .scroll]
        guard (1 ... 6).contains(wireTag) else { return nil }
        self = all[Int(wireTag - 1)]
    }
}

public enum WidgetRenderOperation: UInt16, Equatable, CaseIterable {
    case decodePayload = 1, input = 4
    public var maximumRequestBytes: Int { self == .decodePayload ? 5 + WidgetRenderLimits.maxPayloadBytes : 62 }
    public var maximumReplyBytes: Int { self == .decodePayload ? 4 + WidgetRenderLimits.maxPayloadBytes : 0 }
}

public enum WidgetRenderReply: Equatable {
    case payload(String)

    public func encode() -> Data? {
        guard case let .payload(html) = self else { return nil }
        let count = html.utf8.count
        guard let header = WidgetRustRule.call(.encodeReplyPage, WidgetRustRule.words([UInt64(count)]), 4) else { return nil }
        var data = Data(capacity: 4 + count)
        data.append(contentsOf: header)
        data.append(contentsOf: html.utf8)
        return data
    }
}

public enum WidgetRenderRequest: Equatable {
    case decodePayload(payload: Data, gzipOnly: Bool)
    case input(WidgetRemoteInput)

    public var operation: WidgetRenderOperation { if case .decodePayload = self { return .decodePayload } else { return .input } }

    public var isValid: Bool {
        switch self {
        case let .decodePayload(payload, _): return !payload.isEmpty && payload.count <= WidgetRenderLimits.maxPayloadBytes
        case let .input(event): return event.isValid
        }
    }

    public func encode() -> (operation: WidgetRenderOperation, body: Data)? {
        switch self {
        case let .decodePayload(payload, gzipOnly):
            guard let header = WidgetRustRule.call(.encodeDecodePayload, [gzipOnly ? 1 : 0] + WidgetRustRule.words([UInt64(payload.count)]), 5) else { return nil }
            var data = Data(capacity: 5 + payload.count)
            data.append(contentsOf: header)
            data.append(payload)
            return (.decodePayload, data)
        case let .input(e):
            let raw = [e.kind.wireTag, e.precise ? 1 : 0] + WidgetRustRule.words([e.x.bitPattern, e.y.bitPattern, WidgetRustRule.u(e.clickCount), UInt64(e.modifiers), e.deltaX.bitPattern, e.deltaY.bitPattern, UInt64(e.phase), UInt64(e.momentumPhase)])
            return WidgetRustRule.call(.encodeInput, raw, 62).map { (.input, Data($0)) }
        }
    }

    public init?(_ operation: WidgetRenderOperation, body: Data) {
        guard body.count <= operation.maximumRequestBytes else { return nil }
        switch operation {
        case .decodePayload:
            guard Self.validatesPayload(body), let payload = WidgetRustRule.slice(body, 5, body.count - 5) else { return nil }
            self = .decodePayload(payload: payload, gzipOnly: body[body.startIndex] != 0)
        case .input:
            guard let out = WidgetRustRule.call(.decodeInput, Array(body), 66) else { return nil }
            var r = TelegramRustReader(out)
            guard let tag = r.u8(), let kind = WidgetRemoteInput.Kind(wireTag: tag), let precise = r.u8(), precise <= 1,
                  let x = r.f64(), let y = r.f64(), let clicks = r.i64(), let modsRaw = r.u64(),
                  let dx = r.f64(), let dy = r.f64(), let phRaw = r.u64(), let momRaw = r.u64(),
                  r.offset == out.count,
                  let mods = UInt(exactly: modsRaw), let ph = UInt(exactly: phRaw), let mom = UInt(exactly: momRaw) else { return nil }
            self = .input(WidgetRemoteInput(kind: kind, x: x, y: y, clickCount: clicks, modifiers: mods, deltaX: dx, deltaY: dy, precise: precise != 0, phase: ph, momentumPhase: mom))
        }
    }

    static func validatesPayload(_ body: Data) -> Bool {
        guard (5 ... WidgetRenderOperation.decodePayload.maximumRequestBytes).contains(body.count) else { return false }
        let i = body.startIndex
        return WidgetRustRule.check(.payloadHeader, WidgetRustRule.words([UInt64(body.count)]) + [body[i], body[i + 1], body[i + 2], body[i + 3], body[i + 4]])
    }

    static func decodePayloadReply(_ body: Data) -> WidgetRenderReply? {
        guard (5 ... WidgetRenderOperation.decodePayload.maximumReplyBytes).contains(body.count) else { return nil }
        let i = body.startIndex
        guard WidgetRustRule.check(.validateReplyPage, WidgetRustRule.words([UInt64(body.count)]) + [body[i], body[i + 1], body[i + 2], body[i + 3]]),
              let html = WidgetRustRule.text(body, 4, body.count - 4) else { return nil }
        return .payload(html)
    }

    public func decodeReply(_ body: Data) -> WidgetRenderReply? {
        isValid && operation == .decodePayload ? Self.decodePayloadReply(body) : nil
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
    private var state = WidgetRustRule.words(Array(repeating: 0, count: 9))
    public private(set) var lastFrameNumber = 0

    public init() {}
    public mutating func resetSlots() { _ = WidgetRustRule.step(.clientFramesReset, &state) }

    @discardableResult
    public mutating func registerSlot(_ slot: Int, pixelWidth: Int, pixelHeight: Int, bytesPerRow: Int, allocationBytes: Int) -> Bool {
        WidgetRustRule.step(.clientFramesRegister, &state, [WidgetRustRule.u(slot), WidgetRustRule.u(pixelWidth), WidgetRustRule.u(pixelHeight), WidgetRustRule.u(bytesPerRow), WidgetRustRule.u(allocationBytes)])
    }

    public mutating func acceptFrame(number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int) -> WidgetFrameGeometry? {
        guard let out = WidgetRustRule.call(.clientFramesAccept, state + WidgetRustRule.words([WidgetRustRule.u(number), WidgetRustRule.u(slot), width.bitPattern, height.bitPattern, top.bitPattern, WidgetRustRule.u(sizes)]), 128) else { return nil }
        var r = TelegramRustReader(out); r.offset = 64
        guard let last = r.i64(), let geometry = WidgetFrameGeometry(from: &r), r.offset == out.count else { return nil }
        state = Array(out.prefix(72))
        lastFrameNumber = last
        return geometry
    }
}
