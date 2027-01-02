import Foundation
import TelegramRust

@_spi(WidgetRenderCore)
public enum WidgetRuleOp: UInt8 {
    case payloadHeader = 1, menuCleanTitle
    case acceptableSurface, acceptableDimensions, pixelSize, frameGeometry, snapshotRows
    case clientFramesReset, clientFramesRegister, clientFramesAccept
    case encodeInput, decodeInput, encodeDecodePayload, encodeReplyPage, validateReplyPage
    case decodeServiceChannel, decodeClientChannel, decodeOpenReply, decodeMenuReply
    case inboundRateAllows, mainBudgetTake, mainBudgetGive, diagGateAdmit, diagGateFinish
    case inboundMessageAllows, inboundMessageCost, boundedTextLen
    case menuBound, menuAccepts, inputTrustStep, inputTrustAllowsMenu, inputTrustAdmit, boundSurface, boundResizeDiff
    case startupGateReceive, stageCanvasHeight, stageLayoutInit, stageLayoutResize, stageLayoutViewport
    case acceptsSize, acceptsViewport, acceptableSurfaceDescriptor, surfaceBudgetTake, surfaceBudgetGive
    case validColorMatrix, validSelectionColor, heldSizesHold, heldSizesRelease, planInputDispatch
}

extension TelegramRustReader {
    mutating func i32() -> Int? { u32().map { Int(Int32(bitPattern: $0)) } }
    mutating func i64() -> Int? { u64().map { Int(Int64(bitPattern: $0)) } }

    mutating func paddedString(_ slot: Int) -> String? {
        guard let data = slice(), data.count <= slot, bytes.count - offset >= slot - data.count else { return nil }
        offset += slot - data.count
        return String(decoding: data, as: UTF8.self)
    }
}

@_spi(WidgetRenderCore)
public enum WidgetRustRule {
    static func run(_ op: WidgetRuleOp, _ payload: [UInt8], _ output: inout [UInt8]) -> Bool {
        var unused: UInt8 = 0
        let id = UInt64(op.rawValue)
        return output.isEmpty
            ? telegram_widget_render_rule(id, payload, payload.count, &unused, 0) == TELEGRAM_RUST_DONE
            : telegram_widget_render_rule(id, payload, payload.count, &output, output.count) == TELEGRAM_RUST_DONE
    }

    public static func words(_ values: [UInt64]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(values.count * 8)
        for value in values { bytes.append(littleEndian: value) }
        return bytes
    }

    public static func ok(_ op: WidgetRuleOp, _ values: [UInt64]) -> Bool { check(op, words(values)) }

    static func check(_ op: WidgetRuleOp, _ payload: [UInt8]) -> Bool {
        var output: [UInt8] = []
        return run(op, payload, &output)
    }

    public static func call(_ op: WidgetRuleOp, _ payload: [UInt8], _ count: Int) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: count)
        return run(op, payload, &output) ? output : nil
    }

    static func i64(_ op: WidgetRuleOp, _ payload: [UInt8]) -> Int? {
        guard let out = call(op, payload, 8) else { return nil }
        var r = TelegramRustReader(out)
        guard let value = r.i64(), r.offset == out.count else { return nil }
        return value
    }

    private static func transition<T>(_ op: WidgetRuleOp, _ state: inout [UInt8], _ values: [UInt64], tail: [UInt8] = [], extra: Int, read: (inout TelegramRustReader) -> T?) -> T? {
        guard let out = call(op, state + words(values) + tail, state.count + extra) else { return nil }
        var r = TelegramRustReader(out)
        r.offset = state.count
        guard let value = read(&r), r.offset == out.count else { return nil }
        state = Array(out.prefix(state.count))
        return value
    }

    public static func step(_ op: WidgetRuleOp, _ state: inout [UInt8], _ values: [UInt64] = [], tail: [UInt8] = []) -> Bool {
        transition(op, &state, values, tail: tail, extra: 0) { _ in true } == true
    }

    public static func decide(_ op: WidgetRuleOp, _ state: inout [UInt8], _ values: [UInt64], tail: [UInt8] = []) -> Bool? {
        transition(op, &state, values, tail: tail, extra: 1) { r in r.u8().flatMap { $0 <= 1 ? $0 != 0 : nil } }
    }

    static func stepCount(_ op: WidgetRuleOp, _ state: inout [UInt8], _ values: [UInt64]) -> Int? {
        transition(op, &state, values, extra: 8) { r in r.i64().flatMap { $0 >= 0 ? $0 : nil } }
    }

    public static func f64(_ bytes: [UInt8], at offset: Int) -> Double {
        var r = TelegramRustReader(bytes)
        r.offset = offset
        guard let value = r.f64() else { preconditionFailure() }
        return value
    }

    public static func f64s(_ op: WidgetRuleOp, _ payload: [UInt8], count: Int) -> [Double]? {
        guard let out = call(op, payload, count * 8) else { return nil }
        var r = TelegramRustReader(out)
        var values: [Double] = []
        values.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let value = r.f64() else { return nil }
            values.append(value)
        }
        return r.offset == out.count ? values : nil
    }

    public static func planInputDispatch(_ input: WidgetRemoteInput) -> (action: UInt8, reports: Bool, phase: UInt8, momentum: UInt8, clicks: Int, modifiers: UInt)? {
        let payload = [input.kind.rawValue] + words([
            input.x.bitPattern, input.y.bitPattern, u(input.clickCount), UInt64(input.modifiers),
            input.deltaX.bitPattern, input.deltaY.bitPattern, UInt64(input.phase), UInt64(input.momentumPhase),
        ])
        guard let out = call(.planInputDispatch, payload, 16) else { return nil }
        var r = TelegramRustReader(out)
        guard let action = r.u8(), let reports = r.u8(), reports <= 1,
              let phase = r.u8(), let momentum = r.u8(),
              let clicks = r.i32(), let modsRaw = r.u64(),
              r.offset == out.count, let modifiers = UInt(exactly: modsRaw) else { return nil }
        return (action, reports != 0, phase, momentum, clicks, modifiers)
    }

    public static func u(_ value: Int) -> UInt64 { UInt64(bitPattern: Int64(value)) }

    static func range(_ b: Data, _ o: Int, _ n: Int) -> Range<Data.Index>? {
        guard o >= 0, n >= 0, o <= b.count, n <= b.count - o else { return nil }
        return b.startIndex + o ..< b.startIndex + o + n
    }

    static func slice(_ b: Data, _ o: Int, _ n: Int) -> Data? { range(b, o, n).map { Data(b[$0]) } }

    static func text(_ b: Data, _ o: Int, _ n: Int) -> String? {
        guard let r = range(b, o, n), let value = String(data: b[r], encoding: .utf8) else { return nil }
        return value.utf8.count == n ? value : "\u{feff}" + value
    }
}

public enum WidgetRenderLimits {
    public static let slots = 4
    public static let initialSlots = 2
    public static let maxWidth: Double = 4096
    public static let maxHeight: Double = 16384
    public static let windowThreshold: Double = 1536
    public static let maxPixels = 4096 * 16384
    public static let maxPayloadBytes = 4 * 1024 * 1024
    public static let maxMessageBytes = 4 << 20
    public static let maxSelectedText = 1 << 20
    public static let maxRegions = 256
    public static let maxSurfaces = 8
    public static let maxPendingPayloads = 64
    public static let maxPendingPayloadBytes = 64 * 1024 * 1024

    public static func boundedText(_ text: String, bytes: Int) -> String {
        guard bytes > 0 else { return "" }
        guard text.utf8.count > bytes else { return text }
        let start = max(0, bytes - 3)
        let first = text.utf8.index(text.utf8.startIndex, offsetBy: start)
        let last = text.utf8.index(text.utf8.startIndex, offsetBy: bytes + 1)
        let input = WidgetRustRule.words([WidgetRustRule.u(bytes), WidgetRustRule.u(start)]) + text.utf8[first ..< last]
        guard let count = WidgetRustRule.i64(.boundedTextLen, input), (0 ... bytes).contains(count) else { return "" }
        return String(decoding: text.utf8.prefix(count), as: UTF8.self)
    }

    public static func accepts(slot: Int) -> Bool { slot >= 0 && slot < slots }

    public static func acceptsSize(width: Double, height: Double, scale: Double) -> Bool {
        WidgetRustRule.ok(.acceptsSize, [width.bitPattern, height.bitPattern, scale.bitPattern])
    }

    public static func acceptsViewport(top: Double, height: Double) -> Bool {
        WidgetRustRule.ok(.acceptsViewport, [top.bitPattern, height.bitPattern])
    }

    public static func validSelectionColor(_ values: [Double]) -> Bool {
        values.count == 4 && WidgetRustRule.ok(.validSelectionColor, values.map(\.bitPattern))
    }
}

public struct WidgetFrameGeometry {
    public let scale: CGFloat
    public let top: CGFloat
    public let height: CGFloat
    public let shownSize: CGSize
    public let surfaceSize: CGSize

    internal init?(from r: inout TelegramRustReader) {
        guard let s = r.f64(), let t = r.f64(), let h = r.f64(),
              let sw = r.f64(), let sh = r.f64(), let fw = r.f64(), let fh = r.f64() else { return nil }
        scale = CGFloat(s)
        top = CGFloat(t)
        height = CGFloat(h)
        shownSize = CGSize(width: CGFloat(sw), height: CGFloat(sh))
        surfaceSize = CGSize(width: CGFloat(fw), height: CGFloat(fh))
    }

    public init?(width: Double, height: Double, top: Double, pixelWidth: Int, pixelHeight: Int) {
        let input = WidgetRustRule.words([width.bitPattern, height.bitPattern, top.bitPattern, WidgetRustRule.u(pixelWidth), WidgetRustRule.u(pixelHeight)])
        guard let out = WidgetRustRule.call(.frameGeometry, input, 56) else { return nil }
        var r = TelegramRustReader(out)
        guard let geometry = WidgetFrameGeometry(from: &r), r.offset == out.count else { return nil }
        self = geometry
    }
}
