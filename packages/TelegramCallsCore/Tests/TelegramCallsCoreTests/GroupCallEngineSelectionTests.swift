import XCTest
import TelegramCore
@testable import TelegramCallsCore

final class GroupCallEngineSelectionTests: XCTestCase {
    private func selection(_ data: JSON?, isStream: Bool = false) -> GroupCallEngineSelection {
        return GroupCallEngineSelection.resolve(
            appConfigCustomEngine: GroupCallEngineSelection.appConfigSwitchIsOn(data?[GroupCallEngineSelection.customEngineAppConfigurationKey]),
            isStream: isStream
        )
    }

    func testDefaultIsReference() {
        XCTAssertTrue(selection(nil).usesReferenceEngine)
        XCTAssertTrue(selection(.dictionary([:])).usesReferenceEngine)
    }

    func testTheKillswitchFromTheServerSelectsCustom() {
        XCTAssertFalse(selection(.dictionary(["ios_calls_group_custom_impl": .number(1.0)])).usesReferenceEngine)
        XCTAssertFalse(selection(.dictionary(["ios_calls_group_custom_impl": .bool(true)])).usesReferenceEngine)
        XCTAssertTrue(selection(.dictionary(["ios_calls_group_custom_impl": .number(0.0)])).usesReferenceEngine)
        XCTAssertTrue(selection(.dictionary(["ios_calls_group_custom_impl": .bool(false)])).usesReferenceEngine)
        XCTAssertTrue(selection(.dictionary(["ios_calls_group_custom_impl": .string("1")])).usesReferenceEngine)
    }

    func testStreamAlwaysUsesCustomEngine() {
        XCTAssertFalse(selection(nil, isStream: true).usesReferenceEngine)
        XCTAssertFalse(selection(.dictionary(["ios_calls_group_custom_impl": .number(1.0)]), isStream: true).usesReferenceEngine)
    }

    func testTheShareRunsTheMainConnectionsEngine() {
        XCTAssertTrue(selection(nil).shareUsesReferenceEngine)
        XCTAssertFalse(selection(.dictionary(["ios_calls_group_custom_impl": .bool(true)])).shareUsesReferenceEngine)
        XCTAssertFalse(selection(nil, isStream: true).shareUsesReferenceEngine)
    }

    func testTheBuiltEngineIsCustomUntilTheBridgeHasTheReferenceEngine() {
        XCTAssertFalse(selection(nil).buildsReferenceEngine(bridgeSupportsReferenceEngine: false))
        XCTAssertTrue(selection(nil).buildsReferenceEngine(bridgeSupportsReferenceEngine: true))
        XCTAssertFalse(selection(.dictionary(["ios_calls_group_custom_impl": .bool(true)])).buildsReferenceEngine(bridgeSupportsReferenceEngine: true))
    }

    func testTheAppConfigSwitchTakesANumberOrABool() {
        XCTAssertTrue(GroupCallEngineSelection.appConfigSwitchIsOn(1.0 as Double))
        XCTAssertTrue(GroupCallEngineSelection.appConfigSwitchIsOn(true))
        XCTAssertFalse(GroupCallEngineSelection.appConfigSwitchIsOn(0.0 as Double))
        XCTAssertFalse(GroupCallEngineSelection.appConfigSwitchIsOn(false))
        XCTAssertFalse(GroupCallEngineSelection.appConfigSwitchIsOn(nil))
        XCTAssertFalse(GroupCallEngineSelection.appConfigSwitchIsOn("1"))
    }
}
