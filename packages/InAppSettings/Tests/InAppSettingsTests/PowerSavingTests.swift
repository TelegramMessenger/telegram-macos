import InAppSettings
import XCTest

final class PowerSavingTests: XCTestCase {
    func testAnEffectStopsWhenItIsOffOrPowerIsSaved() {
        var mode = LiteMode.standart
        XCTAssertFalse(mode.isLite(.blur, batteryLevel: 1))
        mode.keys.removeAll { $0 == .blur }
        XCTAssertTrue(mode.isLite(.blur, batteryLevel: 100))
        XCTAssertFalse(mode.isLite(.gif, batteryLevel: 100))
        mode.enabled = true
        XCTAssertTrue(mode.isLite(.gif, batteryLevel: 100))
    }

    func testALowBatteryStopsEveryEffectAtTheChosenLevel() {
        var mode = LiteMode.standart
        mode.lowBatteryPercent = 20
        XCTAssertFalse(mode.isLite(.gif, batteryLevel: 21))
        XCTAssertTrue(mode.isLite(.gif, batteryLevel: 20))
    }

    func testLiquidGlassHasASwitchOfItsOwn() {
        var mode = LiteMode.standart
        XCTAssertFalse(mode.isLite(.liquidGlass, batteryLevel: 100))
        mode.liquidGlassEnabled = false
        XCTAssertTrue(mode.isLite(.liquidGlass, batteryLevel: 100))
    }
}
