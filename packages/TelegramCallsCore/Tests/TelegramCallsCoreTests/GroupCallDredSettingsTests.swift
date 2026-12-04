import XCTest
import TelegramCore
@testable import TelegramCallsCore

final class GroupCallDredSettingsTests: XCTestCase {
    private func resolve(_ data: JSON?) -> GroupCallDredSettings {
        return GroupCallDredSettings.resolve(
            lossValue: data?[GroupCallDredSettings.lossAppConfigurationKey],
            receiveKillswitchValue: data?[GroupCallDredSettings.receiveKillswitchAppConfigurationKey]
        )
    }

    private func loss(_ value: JSON) -> Int32 {
        return resolve(.dictionary(["group_call_dred_loss": value])).fixedPacketLossPercent
    }

    private func receives(_ value: JSON) -> Bool {
        return resolve(.dictionary(["ios_killswitch_disable_group_call_dred_receive": value])).receiveEnabled
    }

    func testNoConfigurationSendsTwentyFivePercentAndReceives() {
        XCTAssertEqual(resolve(nil), GroupCallDredSettings(fixedPacketLossPercent: 25, receiveEnabled: true))
        XCTAssertEqual(resolve(.dictionary([:])), GroupCallDredSettings(fixedPacketLossPercent: 25, receiveEnabled: true))
        XCTAssertEqual(resolve(.dictionary(["voice_chat_send_bitrate": .number(32.0)])), GroupCallDredSettings(fixedPacketLossPercent: 25, receiveEnabled: true))
    }

    func testTrueSendsTwentyFivePercent() {
        XCTAssertEqual(loss(.bool(true)), 25)
    }

    func testFalseOrZeroSendsNothingAndStillReceives() {
        XCTAssertEqual(loss(.bool(false)), 0)
        XCTAssertEqual(loss(.number(0.0)), 0)
        XCTAssertTrue(resolve(.dictionary(["group_call_dred_loss": .bool(false)])).receiveEnabled)
    }

    func testALossFigureFromTheServer() {
        XCTAssertEqual(loss(.number(10.0)), 10)
        XCTAssertEqual(loss(.number(1.0)), 1)
        XCTAssertEqual(loss(.number(100.0)), 100)
        XCTAssertEqual(loss(.number(12.7)), 12)
    }

    func testLossIsClampedToAPercentage() {
        XCTAssertEqual(loss(.number(150.0)), 100)
        XCTAssertEqual(loss(.number(-3.0)), 0)
        XCTAssertEqual(GroupCallDredSettings.resolve(lossValue: Double.nan, receiveKillswitchValue: nil).fixedPacketLossPercent, 25)
        XCTAssertEqual(GroupCallDredSettings.resolve(lossValue: Double.infinity, receiveKillswitchValue: nil).fixedPacketLossPercent, 25)
    }

    func testAValueOfAnotherTypeIsTheDefault() {
        XCTAssertEqual(loss(.string("0")), 25)
        XCTAssertEqual(loss(.array([.number(0.0)])), 25)
        XCTAssertEqual(loss(.dictionary(["a": .number(0.0)])), 25)
        XCTAssertEqual(loss(.null), 25)
    }

    func testTheKillswitchTurnsReceivingOff() {
        XCTAssertFalse(receives(.number(1.0)))
        XCTAssertFalse(receives(.bool(true)))
        XCTAssertTrue(receives(.number(0.0)))
        XCTAssertTrue(receives(.bool(false)))
        XCTAssertTrue(receives(.string("1")))
        XCTAssertEqual(resolve(.dictionary(["ios_killswitch_disable_group_call_dred_receive": .bool(true)])).fixedPacketLossPercent, 25)
    }

    func testOnlyACallWithDredNeedsTheWeights() {
        XCTAssertTrue(resolve(nil).needsWeights)
        XCTAssertTrue(resolve(.dictionary(["group_call_dred_loss": .bool(false)])).needsWeights)
        XCTAssertTrue(resolve(.dictionary(["ios_killswitch_disable_group_call_dred_receive": .bool(true)])).needsWeights)
        XCTAssertFalse(resolve(.dictionary(["group_call_dred_loss": .bool(false), "ios_killswitch_disable_group_call_dred_receive": .bool(true)])).needsWeights)
    }

    func testABridgeWithoutDredGetsDredOffAndNeedsNoWeights() {
        let server = resolve(.dictionary(["group_call_dred_loss": .number(40.0)]))
        XCTAssertEqual(server.available(bridgeSupportsDred: true), GroupCallDredSettings(fixedPacketLossPercent: 40, receiveEnabled: true))
        XCTAssertTrue(server.available(bridgeSupportsDred: true).needsWeights)
        XCTAssertEqual(server.available(bridgeSupportsDred: false), GroupCallDredSettings(fixedPacketLossPercent: 0, receiveEnabled: false))
        XCTAssertFalse(server.available(bridgeSupportsDred: false).needsWeights)
        XCTAssertFalse(resolve(nil).available(bridgeSupportsDred: false).needsWeights)
    }
}
