import XCTest
@testable import CallRules

final class GroupCallMediaSettingsTests: XCTestCase {
    func testEachConfigurationValueReachesItsRule() {
        func settings(_ data: [String: Any]) -> GroupCallMediaSettings {
            GroupCallMediaSettings(isStream: false) { data[$0] }
        }
        let numbers = settings(["group_call_dred_loss": 12.7, "ios_calls_group_custom_impl": 1.0])
        XCTAssertEqual([numbers.fixedPacketLossPercent == 12, numbers.receiveEnabled, numbers.needsWeights, numbers.usesReferenceEngine], [true, true, true, false])
        let flags = settings(["group_call_dred_loss": false, "ios_killswitch_disable_group_call_dred_receive": true, "ios_calls_group_custom_impl": "1"])
        XCTAssertEqual([flags.fixedPacketLossPercent == 0, flags.receiveEnabled, flags.needsWeights, flags.usesReferenceEngine], [true, false, false, true])
    }
}
