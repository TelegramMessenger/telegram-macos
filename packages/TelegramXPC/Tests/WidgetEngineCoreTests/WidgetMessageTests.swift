import Foundation
import WidgetEngineContract
import XCTest

final class WidgetMessageTests: XCTestCase {
    func testMessagesCrossTheRustBridgeFromSlices() {
        var config = WidgetEngineConfiguration(width: 320, height: 200, scale: 2, theme: "dark")
        config.locale = "ru"
        config.features = ["binaryOps", "canvasWords"]
        (config.memoryLimitBytes, config.maximumTimers) = (1 << 20, 7)
        (config.cpuLimit, config.cpuQuota, config.cpuQuotaWindow, config.cpuKillAfter, config.mainThreadQuota) = (1, 2, 3, 4, 5)
        (config.isVisible, config.isProfile, config.canQuery, config.isViewerPremium) = (false, true, true, true)
        config.contentSafeArea = [1, 2, 3, 4, 5, 6]
        (config.themeParameters, config.localStorage, config.sessionStorage) = (["b": "2", "a": "1"], ["l": ""], ["": "s"])
        (config.chatData, config.publicData, config.chatType) = ("chat", "public", "group")
        (config.viewerID, config.viewerFirstName, config.viewerLastName, config.viewerUsername) = (-7, "First", "Last", "user")
        let bytes = WidgetEngineWire.encode(.start(html: "<p>я</p>", config: config))
        guard case let .message(.start(html, decoded))? = WidgetEngineWire.input((Data([9]) + bytes).dropFirst()) else { return XCTFail() }
        XCTAssertEqual(html, "<p>я</p>")
        XCTAssertEqual(decoded, config)
        XCTAssertNil(WidgetEngineWire.input(bytes.dropLast()))
    }
}
