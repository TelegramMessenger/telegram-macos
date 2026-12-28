@testable import InAppSettings
import PlatformServices
import SwiftSignalKit
import XCTest

final class DesktopTextScaleTests: XCTestCase {
    func testTheDesktopsLargeTextIsTheScaleUntilThePersonChoosesOne() {
        let key = "interfaceScale", stored = UserDefaults.settings.object(forKey: key)
        UserDefaults.settings.removeObject(forKey: key)
        defer {
            FastSettings.followDesktopTextScale(1)
            UserDefaults.settings.set(stored, forKey: key)
        }
        var seen: [Int] = []
        let followed = FastSettings.interfaceScaleSignal.start(next: { seen.append($0) })
        defer { followed.dispose() }

        for (factor, percent) in [(1.5, 150), (1.25, 125), (3, 200), (0.5, 50), (Double.nan, 100)] {
            FastSettings.followDesktopTextScale(factor)
            XCTAssertEqual(FastSettings.interfaceScale, percent)
            XCTAssertEqual(seen.last, percent)
        }
        FastSettings.followDesktopTextScale(1.5)
        XCTAssertEqual(FastSettings.steppedScale(100, displayed: 100, step: 0), 150)
        FastSettings.interfaceScale = 110
        FastSettings.followDesktopTextScale(1.25)
        XCTAssertEqual(FastSettings.interfaceScale, 110)
        XCTAssertEqual(seen.last, 110)
    }
}
