import Foundation

struct GroupCallDredSettings: Equatable {
    static let lossAppConfigurationKey = "group_call_dred_loss"
    static let receiveKillswitchAppConfigurationKey = "ios_killswitch_disable_group_call_dred_receive"

    static let defaultFixedPacketLossPercent: Int32 = 25

    var fixedPacketLossPercent: Int32
    var receiveEnabled: Bool

    static func resolve(lossValue: Any?, receiveKillswitchValue: Any?) -> GroupCallDredSettings {
        var loss = GroupCallDredSettings.defaultFixedPacketLossPercent
        if let enabled = lossValue as? Bool {
            loss = enabled ? GroupCallDredSettings.defaultFixedPacketLossPercent : 0
        } else if let value = lossValue as? Double, value.isFinite {
            loss = Int32(max(0.0, min(100.0, value)))
        }
        let receiveEnabled = !GroupCallEngineSelection.appConfigSwitchIsOn(receiveKillswitchValue)
        return GroupCallDredSettings(fixedPacketLossPercent: loss, receiveEnabled: receiveEnabled)
    }

    static let off = GroupCallDredSettings(fixedPacketLossPercent: 0, receiveEnabled: false)

    func available(bridgeSupportsDred: Bool) -> GroupCallDredSettings {
        return bridgeSupportsDred ? self : .off
    }

    var needsWeights: Bool {
        return self.fixedPacketLossPercent > 0 || self.receiveEnabled
    }
}
