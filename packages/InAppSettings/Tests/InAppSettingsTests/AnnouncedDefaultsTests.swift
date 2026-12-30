import Foundation
import InAppSettings
import XCTest

final class AnnouncedDefaultsTests: XCTestCase {
    func testASettingIsAnnouncedToTheObserversOfTheStandardDefaults() {
        let showsIds = DeviceSettings.canViewPeerId, sending = DeviceSettings.sendingType
        var seen: [Bool] = []
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil) { _ in
            seen.append(DeviceSettings.canViewPeerId)
        }
        DeviceSettings.canViewPeerId = !showsIds
        DeviceSettings.canViewPeerId = showsIds
        DeviceSettings.changeSendingType(sending)
        NotificationCenter.default.removeObserver(observer)
        XCTAssertEqual(seen, [!showsIds, showsIds, showsIds])
    }
}
