package struct GroupCallMediaSettings: Equatable {
    package static let lossAppConfigurationKey = "group_call_dred_loss"
    package static let receiveKillswitchAppConfigurationKey = "ios_killswitch_disable_group_call_dred_receive"
    package static let customEngineAppConfigurationKey = "ios_calls_group_custom_impl"

    package let usesReferenceEngine: Bool
    package let fixedPacketLossPercent: Int32
    package let receiveEnabled: Bool
    package let needsWeights: Bool

    package init(isStream: Bool, value: (String) -> Any?) {
        var input: [UInt8] = [isStream ? 1 : 0]
        for key in [Self.customEngineAppConfigurationKey, Self.lossAppConfigurationKey, Self.receiveKillswitchAppConfigurationKey] {
            let (tag, number): (UInt8, Double) = switch value(key) {
            case let flag as Bool: (flag ? 2 : 1, 0)
            case let number as Double: (3, number)
            default: (0, 0)
            }
            input += [tag] + littleEndian(number.bitPattern)
        }
        let answer = callRule(83, input)
        self.usesReferenceEngine = answer[0] == 1
        self.fixedPacketLossPercent = Int32(answer[1])
        self.receiveEnabled = answer[2] == 1
        self.needsWeights = answer[3] == 1
    }
}
