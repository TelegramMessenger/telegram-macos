import PlatformServices
import TelegramCore
import XCTest
@testable import WebAppUI

final class WebAppPageLoadErrorTests: XCTestCase {
    func testOnlyRealFailuresShowTheErrorScreen() {
        for error in [PlatformWebLoadError.hostNotFound, .fileNotFound, .other] { XCTAssertEqual(webAppPageLoadError(error), .generic) }
        for error in [PlatformWebLoadError.cancelled, .interrupted] { XCTAssertNil(webAppPageLoadError(error)) }
    }
}
