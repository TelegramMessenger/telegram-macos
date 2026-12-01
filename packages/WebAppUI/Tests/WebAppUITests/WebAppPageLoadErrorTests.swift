import XCTest
import TelegramCore
@testable import WebAppUI

final class WebAppPageLoadErrorTests: XCTestCase {
    func testOfflineLoadShowsTheErrorScreen() {
        XCTAssertEqual(webAppPageLoadError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)), .generic)
    }

    func testServerAndTlsFailuresShowTheErrorScreen() {
        XCTAssertEqual(webAppPageLoadError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost)), .generic)
        XCTAssertEqual(webAppPageLoadError(NSError(domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed)), .generic)
        XCTAssertEqual(webAppPageLoadError(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)), .generic)
    }

    func testCancelledNavigationIsNotAnError() {
        XCTAssertNil(webAppPageLoadError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
    }

    func testFrameLoadInterruptedByPolicyIsNotAnError() {
        XCTAssertNil(webAppPageLoadError(NSError(domain: "WebKitErrorDomain", code: 102)))
    }
}
