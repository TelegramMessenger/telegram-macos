import TelegramRust

public enum ChangeLocation: Hashable, Codable {
    case end
    case start
    case at(Px)
    case whole
    case reflow

    public func map(pointPx p: Px, oldHeightPx h: Px, newHeightPx h2: Px) -> Px {
        var input: [UInt64] = []
        PositionCodec.appendLocation(self, to: &input)
        input.append(UInt64(bitPattern: p))
        input.append(UInt64(bitPattern: h))
        input.append(UInt64(bitPattern: h2))
        var out: [UInt64] = [0]
        _ = telegram_chat_position_map_location(0, input, input.count * 8, &out, 8)
        return Int64(bitPattern: out[0])
    }
}
