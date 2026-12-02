import CallCaptions
@testable import GroupCallScreenUI
import XCTest

final class GroupCallCaptionTextTests: XCTestCase {
    func testEngineStatusesDoNotBecomeTranscriptRows() {
        let staleLine = CallCaptionsState.Line(id: 1, speaker: 101, text: "Previous caption", isFinal: true)
        for status: CallCaptionsState.Status in [.off, .preparing, .downloading(0.49), .unavailable, .failed] {
            let state = CallCaptionsState(status: status, lines: [staleLine])
            XCTAssertEqual(GroupCallLoomLibrary.captionText(state, nameForSpeaker: { _ in "Ada" }), "")
        }
        XCTAssertEqual(GroupCallLoomLibrary.captionText(.init(status: .active), nameForSpeaker: { _ in "Ada" }), "")
    }

    func testTranscriptKeepsSpeakerOrderAndDoesNotChangeWhenItBecomesFinal() {
        let fullName = "Ada with a participant display name longer than thirty characters"
        let other = CallCaptionsState.Line(id: 17, speaker: 102, text: "Let’s start", isFinal: true)
        let expected = "\(fullName): Welcome to the call\nLet’s start"
        for isFinal in [false, true] {
            let latest = CallCaptionsState.Line(id: 18, speaker: 101, text: "Welcome to the call", isFinal: isFinal)
            let state = CallCaptionsState(status: .active, lines: [latest, other])
            XCTAssertEqual(GroupCallLoomLibrary.captionText(state) { $0 == 101 ? fullName : nil }, expected)
        }
    }
}
