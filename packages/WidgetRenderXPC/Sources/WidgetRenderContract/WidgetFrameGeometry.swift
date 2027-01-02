import Foundation
import TelegramRust

enum WidgetRuleOp: UInt8 {
    case payloadHeader = 1, menuAsciiTitles
    case acceptableSurface, acceptableDimensions, pixelSize, frameGeometry, snapshotRows
    case clientFramesReset, clientFramesRegister, clientFramesAccept
    case encodeInput, decodeInput, encodeDecodePayload, encodeReplyPage, validateReplyPage
    case decodeServiceChannel, decodeClientChannel, decodeOpenReply, decodeMenuReply
}

extension TelegramRustReader {
    mutating func i32() -> Int? { u32().map { Int(Int32(bitPattern: $0)) } }
    mutating func i64() -> Int? { u64().map { Int(Int64(bitPattern: $0)) } }
}

enum WidgetRustRule {
    static func run(_ op: WidgetRuleOp, _ payload: [UInt8], _ output: inout [UInt8]) -> Bool {
        var unused: UInt8 = 0
        let id = UInt64(op.rawValue)
        return output.isEmpty
            ? telegram_widget_render_rule(id, payload, payload.count, &unused, 0) == TELEGRAM_RUST_DONE
            : telegram_widget_render_rule(id, payload, payload.count, &output, output.count) == TELEGRAM_RUST_DONE
    }

    static func words(_ values: [UInt64]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(values.count * 8)
        for value in values { bytes.append(littleEndian: value) }
        return bytes
    }

    static func ok(_ op: WidgetRuleOp, _ values: [UInt64]) -> Bool { var o: [UInt8] = []; return run(op, words(values), &o) }
    static func check(_ op: WidgetRuleOp, _ payload: [UInt8]) -> Bool { var o: [UInt8] = []; return run(op, payload, &o) }
    static func call(_ op: WidgetRuleOp, _ payload: [UInt8], _ count: Int) -> [UInt8]? {
        var o = [UInt8](repeating: 0, count: count); return run(op, payload, &o) ? o : nil
    }

    static func step(_ op: WidgetRuleOp, _ state: inout [UInt8], _ values: [UInt64] = []) -> Bool {
        guard let o = call(op, state + words(values), state.count) else { return false }
        state = o
        return true
    }

    static func u(_ value: Int) -> UInt64 { UInt64(bitPattern: Int64(value)) }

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
    public static let slots = 4, initialSlots = 2
    public static let maxWidth: Double = 4096, maxHeight: Double = 16384, windowThreshold: Double = 1536
    public static let maxPixels = 4096 * 16384, maxPayloadBytes = 4 * 1024 * 1024, maxMessageBytes = 4 << 20
    public static let maxSelectedText = 1 << 20, maxRegions = 256, maxSurfaces = 8
    public static let maxPendingPayloads = 64, maxPendingPayloadBytes = 64 * 1024 * 1024

    public static func boundedText(_ text: String, bytes: Int) -> String {
        guard bytes > 0 else { return "" }
        guard text.utf8.count > bytes else { return text }
        var end = text.utf8.index(text.utf8.startIndex, offsetBy: bytes)
        while end.samePosition(in: text.unicodeScalars) == nil { text.utf8.formIndex(before: &end) }
        return String(text[..<end])
    }

    public static func accepts(slot: Int) -> Bool { slot >= 0 && slot < slots }

    public static func acceptsSize(width: Double, height: Double, scale: Double) -> Bool {
        width.isFinite && height.isFinite && scale.isFinite && width > 0 && width <= maxWidth && height > 0 && height <= maxHeight && scale >= 1 && scale <= 4
    }

    public static func acceptsViewport(top: Double, height: Double) -> Bool {
        top.isFinite && height.isFinite && top > -maxHeight && top <= maxHeight && height > 0 && height <= maxHeight
    }
}

public struct WidgetFrameGeometry {
    public let scale: CGFloat, top: CGFloat, height: CGFloat
    public let shownSize: CGSize, surfaceSize: CGSize

    internal init?(from r: inout TelegramRustReader) {
        guard let s = r.f64(), let t = r.f64(), let h = r.f64(),
              let sw = r.f64(), let sh = r.f64(), let fw = r.f64(), let fh = r.f64() else { return nil }
        scale = CGFloat(s); top = CGFloat(t); height = CGFloat(h)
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
