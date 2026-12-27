@testable import MediaRecorder
@testable import StoriesUI
import XCTest

final class StoryRecordingOwnerTests: XCTestCase {
    func testRecordingEndsWithItsStory() {
        final class RecordingProbe: ChatRecordingState {
            var stops = 0
            override func stop() { stops += 1 }
        }
        let interaction = StoryInteraction(presentation: .init(focusedStoryId: .init(peerId: .init(1), id: 1)))
        let next: (inout StoryInteraction.State) -> Void = { $0.focusedStoryId = .init(peerId: .init(1), id: 2) }
        for leave in [next, { $0.closed = true }] {
            let recorder = RecordingProbe(autohold: true)
            interaction.update { $0.inputRecording = recorder }
            interaction.update { $0.isPaused.toggle() }
            XCTAssertTrue(interaction.presentation.inputRecording === recorder)
            XCTAssertEqual(recorder.stops, 0)
            interaction.update(leave)
            XCTAssertNil(interaction.presentation.inputRecording)
            XCTAssertTrue(recorder.isCancelled)
            XCTAssertEqual(recorder.stops, 1)
        }
    }
}
