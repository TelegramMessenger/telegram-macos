import TelegramRust

public enum ChangeLocation: Hashable, Codable {
    case end
    case start
    case at(Px)
    case whole
    case reflow

    public func map(pointPx p: Px, oldHeightPx h: Px, newHeightPx h2: Px) -> Px {
        var input: [UInt64] = [20]
        PositionCodec.appendLocation(self, to: &input)
        input.append(UInt64(bitPattern: p))
        input.append(UInt64(bitPattern: h))
        input.append(UInt64(bitPattern: h2))
        var out: [UInt64] = [0]
        _ = telegram_chat_position_geom_query(0, input, input.count * 8, &out, 8)
        return Int64(bitPattern: out[0])
    }

    public func mapIntoRegroup(memberOffsetPx: Px, pointPx: Px, runHeightPx: Px, newHeightPx: Px) -> Px {
        var input: [UInt64] = [21]
        PositionCodec.appendLocation(self, to: &input)
        input.append(UInt64(bitPattern: memberOffsetPx))
        input.append(UInt64(bitPattern: pointPx))
        input.append(UInt64(bitPattern: runHeightPx))
        input.append(UInt64(bitPattern: newHeightPx))
        var out: [UInt64] = [0]
        _ = telegram_chat_position_geom_query(0, input, input.count * 8, &out, 8)
        return Int64(bitPattern: out[0])
    }
}
