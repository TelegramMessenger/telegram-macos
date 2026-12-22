import XCTest
@testable import TelegramCallsCore

final class ScreenCaptureMicrophoneTests: XCTestCase {
    func testMicrophoneChangedInThePickerIsApplied() {
        XCTAssertTrue(mutedAfterScreenCapturePicker(mutedAtOpen: false, isMuted: false, wantsToSpeak: false))
        XCTAssertFalse(mutedAfterScreenCapturePicker(mutedAtOpen: true, isMuted: true, wantsToSpeak: true))
    }

    func testUntouchedMicrophoneKeepsTheCurrentCallState() {
        for isMuted in [false, true] {
            XCTAssertEqual(mutedAfterScreenCapturePicker(mutedAtOpen: false, isMuted: isMuted, wantsToSpeak: true), isMuted)
            XCTAssertEqual(mutedAfterScreenCapturePicker(mutedAtOpen: true, isMuted: isMuted, wantsToSpeak: false), isMuted)
        }
    }
}
