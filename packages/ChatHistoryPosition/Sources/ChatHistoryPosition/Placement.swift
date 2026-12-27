import TelegramRust

public struct FocusRect: Hashable, Codable {
    public var minPx: Px
    public var maxPx: Px

    public init(minPx: Px, maxPx: Px) {
        self.minPx = minPx
        self.maxPx = maxPx
    }

    public var midPx: Px { floorDivide(minPx + maxPx, 2) }
}

public enum Placement: Hashable, Codable {
    case newestEdge
    case oldestEdge
    case top(RowKey, gapPx: Px)
    case bottom(RowKey, gapPx: Px)
    case center(RowKey)
    case rect(RowKey, FocusRect)
    case minimalVisible(RowKey)
    case keep(RowKey)

    public var key: RowKey? {
        switch self {
        case .newestEdge, .oldestEdge:
            return nil
        case .top(let k, _), .bottom(let k, _), .center(let k), .rect(let k, _), .minimalVisible(let k), .keep(let k):
            return k
        }
    }

    public func replacingKey(_ key: RowKey) -> Placement {
        switch self {
        case .newestEdge, .oldestEdge: self
        case .top(_, let gap): .top(key, gapPx: gap)
        case .bottom(_, let gap): .bottom(key, gapPx: gap)
        case .center: .center(key)
        case .rect(_, let rect): .rect(key, rect)
        case .minimalVisible: .minimalVisible(key)
        case .keep: .keep(key)
        }
    }
}

enum EdgeClamp: UInt8, Hashable {
    case newest
    case oldest
}

struct PlacementFrame: Hashable {
    var lines: Lines
    var offsetPx: Px
    var bottomSlackPx: Px
    var pin: PinTarget
    var scanLimit: Int
}

struct PlacementResult: Hashable {
    var offsetPx: Px
    var landing: Anchor?
    var clamp: EdgeClamp?
}

extension RowGeometry {
    func scrollRange(in frame: PlacementFrame) -> ClosedRange<Px> {
        var input: [UInt64] = [15]
        PositionCodec.appendPlacementFrame(frame, to: &input)
        var out: [UInt64] = [0, 0]
        _ = telegram_chat_position_geom_query(handle, input, input.count * 8, &out, 16)
        return Int64(bitPattern: out[0])...Int64(bitPattern: out[1])
    }

    func pinOffset(in frame: PlacementFrame) -> Px {
        var input: [UInt64] = [16]
        PositionCodec.appendPlacementFrame(frame, to: &input)
        var out: [UInt64] = [0]
        _ = telegram_chat_position_geom_query(handle, input, input.count * 8, &out, 8)
        return Int64(bitPattern: out[0])
    }

    func solve(_ anchor: Anchor, lines: Lines) -> Px? {
        var input: [UInt64] = [17]
        PositionCodec.appendAnchor(anchor, to: &input)
        PositionCodec.appendLines(lines, to: &input)
        var out: [UInt64] = [0, 0]
        guard telegram_chat_position_geom_query(handle, input, input.count * 8, &out, 16) == TELEGRAM_RUST_DONE, out[0] != 0 else { return nil }
        return Int64(bitPattern: out[1])
    }

    func rebase(_ anchor: Anchor, at offset: Px, lines: Lines) -> Anchor {
        var input: [UInt64] = [18]
        PositionCodec.appendAnchor(anchor, to: &input)
        input.append(UInt64(bitPattern: offset))
        PositionCodec.appendLines(lines, to: &input)
        var out: [UInt64] = [0, 0, 0, 0]
        guard telegram_chat_position_geom_query(handle, input, input.count * 8, &out, 32) == TELEGRAM_RUST_DONE else { return anchor }
        return PositionCodec.decodeAnchor(out, at: 0)
    }

    func place(_ placement: Placement, in frame: PlacementFrame) -> PlacementResult? {
        var input: [UInt64] = [19]
        PositionCodec.appendPlacement(placement, to: &input)
        PositionCodec.appendPlacementFrame(frame, to: &input)
        var out: [UInt64] = [0, 0, 0, 0, 0, 0, 0, 0]
        guard telegram_chat_position_geom_query(handle, input, input.count * 8, &out, 64) == TELEGRAM_RUST_DONE, out[0] != 0 else { return nil }
        let landing = out[2] != 0 ? PositionCodec.decodeAnchor(out, at: 3) : nil
        let clamp: EdgeClamp? = switch out[7] { case 1: .newest; case 2: .oldest; default: nil }
        return PlacementResult(offsetPx: Int64(bitPattern: out[1]), landing: landing, clamp: clamp)
    }
}
