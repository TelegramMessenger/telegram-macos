@testable import MediaRecorder
@testable import StoriesUI
import XCTest

final class StoryRecordingOwnerTests: XCTestCase {
    func testRecordingEndsWithItsStory() {
        final class RecordingProbe: ChatRecordingState {
            var stops = 0
            override func stop() { stops += 1 }
        }
        let interaction = StoryInteraction(presentation: .init(_inTransition: true, focusedStoryId: .init(peerId: .init(1), id: 1)))
        let next: (inout StoryInteraction.State) -> Void = { $0.focusedStoryId = .init(peerId: .init(1), id: 2) }
        interaction.startRecording { RecordingProbe(autohold: true) }
        XCTAssertNil(interaction.presentation.inputRecording)
        interaction.update { $0._inTransition = false }
        for leave in [next, { $0.closed = true }] {
            let recorder = RecordingProbe(autohold: true)
            interaction.startRecording { recorder }
            interaction.startRecording { RecordingProbe(autohold: true) }
            interaction.update { $0.isPaused.toggle() }
            XCTAssertTrue(interaction.presentation.inputRecording === recorder)
            XCTAssertEqual(recorder.stops, 0)
            interaction.update(leave)
            XCTAssertNil(interaction.presentation.inputRecording)
            XCTAssertTrue(recorder.isCancelled)
            XCTAssertEqual(recorder.stops, 1)
        }
    }

    func testDelayedRecordingIsDiscarded() throws {
        let interaction = StoryInteraction(presentation: .init(focusedStoryId: .init(peerId: .init(1), id: 1)))
        let deliver = interaction.recordingSender { _, _ in XCTFail("Sent to the next story") }
        interaction.update { $0.focusedStoryId = .init(peerId: .init(1), id: 2) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        deliver([.init(path: file.path)], nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
