import LoomCore
import OnDeviceSpeech
@testable import GroupCallScreenUI
import XCTest

final class GroupCallCaptionTextTests: XCTestCase {
    func testCaptionLinesAndTheirStatusReachTheDocumentRawInTranscriptOrder() {
        let latest = CallCaptionsState.Line(id: 18, speaker: 101, text: "Welcome to the call", isFinal: false)
        let other = CallCaptionsState.Line(id: 17, speaker: 102, text: "Let’s start", isFinal: true)
        let lines: Value = .list([
            .record(["speaker": .int(101), "text": .string("Welcome to the call")]),
            .record(["speaker": .int(102), "text": .string("Let’s start")]),
        ])
        for status: CallCaptionsState.Status in [.off, .preparing, .downloading(0.49), .unavailable, .failed, .active] {
            XCTAssertEqual(GroupCallLoomSession.captionRecords(CallCaptionsState(status: status, lines: [latest, other])), lines)
        }
        XCTAssertEqual(GroupCallLoomSession.captionStatus(CallCaptionsState(status: .active, lines: [])), "active")
        XCTAssertEqual(GroupCallLoomSession.captionStatus(CallCaptionsState(status: .off, lines: [latest])), "off")
    }
}
