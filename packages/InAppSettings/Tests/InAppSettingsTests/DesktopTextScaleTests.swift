@testable import InAppSettings
import SwiftSignalKit
import XCTest

final class DesktopTextScaleTests: IsolatedSettingsTestCase {
    func testTheDesktopsLargeTextIsTheScaleUntilThePersonChoosesOne() {
        defer { DeviceSettings.followDesktopTextScale(1) }
        var seen: [Int] = []
        let followed = DeviceSettings.interfaceScaleSignal.start(next: { seen.append($0) })
        defer { followed.dispose() }

        for (factor, percent) in [(1.5, 150), (1.25, 125), (3, 200), (0.5, 50), (Double.nan, 100)] {
            DeviceSettings.followDesktopTextScale(factor)
            XCTAssertEqual(DeviceSettings.interfaceScale, percent)
            XCTAssertEqual(seen.last, percent)
        }
        DeviceSettings.followDesktopTextScale(1.5)
        XCTAssertEqual(InterfaceRules.steppedScale(100, displayed: 100, step: 0), 150)
        DeviceSettings.interfaceScale = 110
        DeviceSettings.followDesktopTextScale(1.25)
        XCTAssertEqual(DeviceSettings.interfaceScale, 110)
        XCTAssertEqual(seen.last, 110)
    }
}
