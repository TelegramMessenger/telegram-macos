import SwiftSignalKit
import XCTest
@testable import WebAppUI

final class WebAppMiniAppReplyTests: XCTestCase {
    private func phoneAnswers(_ values: [Bool]) -> [Bool] {
        let share = Signal<Bool, NoError> { subscriber in
            for value in values { subscriber.putNext(value) }
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var answers: [Bool] = []
        _ = WebAppMiniAppReply.phoneShare(share).start(next: { answers.append($0) })
        return answers
    }

    func testPhoneShareAnswersOnceWhenTheShareNeverReportsSuccess() {
        XCTAssertEqual(phoneAnswers([]), [false])
        XCTAssertEqual(phoneAnswers([false]), [false])
    }

    func testPhoneShareReportsSentOnlyAfterASuccessfulShare() {
        XCTAssertEqual(phoneAnswers([true]), [true])
        XCTAssertEqual(phoneAnswers([false, true]), [true])
        XCTAssertEqual(phoneAnswers([true, true]), [true])
    }

    func testFullscreenRequestFailsWhenAlreadyFullscreen() {
        XCTAssertEqual(WebAppMiniAppReply.fullscreenFailure(isFullScreen: true)?.name, "fullscreen_failed")
        XCTAssertEqual(WebAppMiniAppReply.fullscreenFailure(isFullScreen: true)?.data, "{error: \"ALREADY_FULLSCREEN\"}")
        XCTAssertNil(WebAppMiniAppReply.fullscreenFailure(isFullScreen: false))
    }
}
