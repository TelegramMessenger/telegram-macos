import Foundation
import XCTest
@testable import MiniAppSecurity

final class MiniAppAnswerTests: XCTestCase {
    private func fields(_ event: MiniAppAnswer.Event?) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(event).data.utf8)) as? NSDictionary)
    }

    func testMissingFeaturesAreAnsweredAsDocumented() throws {
        let unsupported: NSDictionary = ["error": "UNSUPPORTED"]
        let answers: [(String, String, NSDictionary)] = [
            ("web_app_check_home_screen", "home_screen_checked", ["status": "unsupported"]),
            ("web_app_add_to_home_screen", "home_screen_failed", unsupported),
            ("web_app_start_accelerometer", "accelerometer_failed", unsupported),
            ("web_app_stop_accelerometer", "accelerometer_failed", unsupported),
            ("web_app_start_gyroscope", "gyroscope_failed", unsupported),
            ("web_app_stop_gyroscope", "gyroscope_failed", unsupported),
            ("web_app_start_device_orientation", "device_orientation_failed", unsupported),
            ("web_app_stop_device_orientation", "device_orientation_failed", unsupported),
            ("web_app_open_scan_qr_popup", "scan_qr_popup_closed", [:]),
        ]
        for (request, name, data) in answers {
            let answer = MiniAppAnswer.unsupported(request)
            XCTAssertEqual(answer?.name, name, request)
            XCTAssertEqual(try fields(answer), data, request)
        }
    }

    func testRequestsWithoutAnAnswerStaySilent() {
        for request in ["", "unknown", "web_app_close_scan_qr_popup", "web_app_hide_keyboard", "web_app_trigger_haptic_feedback",
                        "web_app_setup_swipe_behavior", "web_app_toggle_orientation_lock", "accelerometer_failed", "WEB_APP_CHECK_HOME_SCREEN"] {
            XCTAssertNil(MiniAppAnswer.unsupported(request), request)
        }
    }

    func testAShareFailsForADocumentedReason() {
        XCTAssertEqual([MiniAppAnswer.ShareFailure.declined, .notSent, .unknown].map(\.rawValue), ["USER_DECLINED", "MESSAGE_SEND_FAILED", "UNKNOWN_ERROR"])
    }

    func testAPageHearsOnlyWhenItsVisibilityChanges() throws {
        var visibility = MiniAppVisibility()
        XCTAssertNil(visibility.update(hasWindow: true, isMinimized: false))
        for (hasWindow, isMinimized) in [(false, false), (true, true)] {
            let hidden = visibility.update(hasWindow: hasWindow, isMinimized: isMinimized)
            XCTAssertEqual(hidden?.name, "visibility_changed")
            XCTAssertEqual(try fields(hidden), ["is_visible": false])
            XCTAssertNil(visibility.update(hasWindow: false, isMinimized: true))
            XCTAssertNil(visibility.update(hasWindow: hasWindow, isMinimized: isMinimized))
            XCTAssertEqual(try fields(visibility.update(hasWindow: true, isMinimized: false)), ["is_visible": true])
            XCTAssertNil(visibility.update(hasWindow: true, isMinimized: false))
        }
    }
}
