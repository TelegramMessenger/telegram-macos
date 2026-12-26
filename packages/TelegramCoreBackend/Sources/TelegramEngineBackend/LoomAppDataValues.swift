import LoomCore
import Postbox
import TelegramCore

public extension Value {
    static func optionalString(_ value: String?) -> Value { value.map(Value.string) ?? .null }
    static func integer<T: BinaryInteger>(_ value: T) -> Value { .int(Int(value)) }
    static func optionalInt<T: BinaryInteger>(_ value: T?) -> Value { value.map(integer) ?? .null }
    static func peerKey(_ id: PeerId) -> Value { .string(String(id.toInt64())) }
}

public extension ChannelBoostStatus {
    var loomBoostStatus: Value {
        ["level": .integer(level), "boosts": .integer(boosts), "current": .integer(currentLevelBoosts),
         "next": .optionalInt(nextLevelBoosts), "premiumValue": .double(premiumAudience?.value ?? 0),
         "premiumTotal": .double(premiumAudience?.total ?? 0)]
    }
}
