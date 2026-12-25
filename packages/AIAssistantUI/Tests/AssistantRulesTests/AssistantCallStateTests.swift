import XCTest
@testable import AssistantRules

final class AssistantCallStateTests: XCTestCase {
    func testNotesThatCannotStartSaySoOnce() {
        var call = AssistantCallState()
        XCTAssertTrue(call.failsForTheFirstTime())
        call.micEnabled = true
        XCTAssertFalse(call.failsForTheFirstTime())
        call.speakers = ["Anna"]
        XCTAssertFalse(call.failsForTheFirstTime())
        var next = AssistantCallState()
        XCTAssertTrue(next.failsForTheFirstTime())
    }

    func testTheFirstSpeakerOfACallHasAName() {
        var call = AssistantCallState()
        XCTAssertNil(call.speaker)
        call.speakers = ["Boris", "Anna"]
        XCTAssertEqual(call.speaker, "Anna & Boris")
        call.speakers = ["Boris"]
        XCTAssertEqual(call.speaker, "Boris")
        call.speakers = []
        XCTAssertNil(call.speaker)
    }

    func testTheMicrophoneIsOffUntilTheCallSaysThatItIsOn() {
        var call = AssistantCallState()
        XCTAssertFalse(call.micEnabled)
        call.micEnabled = true
        XCTAssertTrue(call.micEnabled)
    }
}
