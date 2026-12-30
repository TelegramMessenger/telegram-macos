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

    func testTheHoldLockStandsAboveTheMicrophoneAndStaysWhenItIsDraggedUp() {
        let bar = CGRect(x: 0, y: 430, width: 403, height: 50)
        let rest = StoryRecorderOverlayWindowController.frames(over: bar)
        let dragged = StoryRecorderOverlayWindowController.frames(over: bar, rise: 40)
        XCTAssertEqual(rest.mic, CGRect(x: 318, y: 395, width: 120, height: 120))
        XCTAssertEqual(rest.lock, CGRect(x: 365.5, y: 305, width: 26, height: 50))
        XCTAssertEqual(dragged.mic, rest.mic.offsetBy(dx: 0, dy: -40))
        XCTAssertEqual(dragged.lock, rest.lock)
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
