import AppAnalytics
import Foundation
import SwiftSignalKit
import XCTest
@testable import MediaRecorder

private final class RecordingProbe: ChatRecordingState {
    var calls: [String] = []
    var trims: [Range<Double>] = []
    var trim: (Range<Double>) -> Signal<Bool, NoError> = { _ in .single(true) }

    override func stop() { calls.append("stop") }
    override func resume() { calls.append("resume") }
    override func dispose() { calls.append("dispose") }
    override func closeRecorderModal() { calls.append("close") }
    override func performTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        trims.append(range)
        return trim(range)
    }
}

private final class Chat {
    let name: String
    init(_ name: String) { self.name = name }
}

final class ChatRecordingStateTests: XCTestCase {
    private let chat = Chat("chat")
    private var handed: [String] = []
    private var cleared: [String] = []

    override func setUp() {
        super.setUp()
        handed = []
        cleared = []
        MediaRecorderHooks.install(MediaRecorderHooks(
            setPendingRecording: { [unowned self] chat, _, _, _ in handed.append((chat as? Chat)?.name ?? "?") },
            clearRecordingState: { [unowned self] chat in cleared.append((chat as? Chat)?.name ?? "?") }))
    }

    private func settle() {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 30)
    }

    private func trimmed(_ lower: Double, _ upper: Double, of duration: Double = 10) -> RecordingProbe {
        let recording = RecordingProbe(autohold: false)
        recording.updateTrimRange(lower ..< upper, duration: duration)
        return recording
    }

    private func submission(_ recording: ChatRecordingState) -> ChatRecordingSubmissionState {
        var value = ChatRecordingSubmissionState.idle
        recording.submissionState.get().start(next: { value = $0 }).dispose()
        return value
    }

    private func applied(_ recording: ChatRecordingState) -> [Bool] {
        var results: [Bool] = []
        _ = recording.applyTrimAndResume().start(next: { results.append($0) })
        settle()
        return results
    }

    func testOnlyARangeThatCutsSomethingCountsAsATrim() {
        let cases: [(Range<Double>, Bool)] = [(0 ..< 10, false), (0.005 ..< 9.995, false), (0.02 ..< 10, true), (0 ..< 9.98, true), (3 ..< 4, true)]
        for (range, cuts) in cases {
            let recording = trimmed(range.lowerBound, range.upperBound)
            XCTAssertEqual(recording.isTrimmed, cuts, "\(range)")
            XCTAssertEqual(recording.pendingTrimRange, cuts ? range : nil, "\(range)")
        }
        let unknown = RecordingProbe(autohold: false)
        unknown.updateTrimRange(2 ..< 3)
        XCTAssertFalse(unknown.isTrimmed)
        XCTAssertNil(unknown.pendingTrimRange)
    }

    func testALostMicrophoneOffersOnlyWhatIsLongEnoughToBeSent() {
        for (recorded, offered) in [(0.0, 0.0), (0.5, 0.0), (0.6, 0.6)] {
            XCTAssertEqual(ChatRecordingStatus(.interrupted(.microphone, duration: recorded)), .interrupted(.microphone, duration: offered))
        }
        XCTAssertEqual(ChatRecordingStatus(.paused(duration: 0.3)), .paused(duration: 0.3))
        XCTAssertEqual(ChatRecordingStatus(.recording(duration: 0.3, durationMediaTimestamp: 7)), .recording(duration: 0.3))
    }

    func testSendingHandsTheRecordingOverOnceAndStopsIt() {
        let recording = RecordingProbe(autohold: false)
        recording.send(from: chat, via: .unknown)
        XCTAssertEqual(recording.calls, ["stop", "close"])
        XCTAssertEqual(handed, ["chat"])
        XCTAssertEqual(cleared, ["chat"])
        XCTAssertFalse(recording.isPreparingSubmission)
        recording.send(from: chat, via: .unknown)
        XCTAssertEqual(handed, ["chat"])
        XCTAssertEqual(recording.calls, ["stop", "close"])
    }

    func testATrimmedRecordingIsTrimmedBeforeItIsHandedOver() {
        let recording = trimmed(2, 8)
        recording.send(from: chat, via: .unknown)
        settle()
        XCTAssertEqual(recording.trims, [2 ..< 8])
        XCTAssertEqual(handed, ["chat"])
        XCTAssertNil(recording.pendingTrimRange)
        XCTAssertEqual(recording.calls, ["stop", "close"])
    }

    func testAFailedTrimSendsNothingAndKeepsTheRangeForAnotherTry() {
        let recording = trimmed(2, 8)
        recording.trim = { _ in .single(false) }
        recording.send(from: chat, via: .unknown)
        settle()
        XCTAssertEqual(handed, [])
        XCTAssertEqual(submission(recording), .failed)
        XCTAssertFalse(recording.isPreparingSubmission)
        XCTAssertEqual(recording.pendingTrimRange, 2 ..< 8)
        recording.trim = { _ in .single(true) }
        recording.send(from: chat, via: .unknown)
        settle()
        XCTAssertEqual(handed, ["chat"])
    }

    func testATrimThatLostItsRangeWhileItRanIsNotAccepted() {
        let recording = trimmed(2, 8)
        recording.trim = { [unowned recording] _ in
            recording.updateTrimRange(3 ..< 8)
            return .single(true)
        }
        recording.send(from: chat, via: .unknown)
        settle()
        XCTAssertEqual(handed, [])
        XCTAssertEqual(submission(recording), .failed)
        XCTAssertEqual(recording.pendingTrimRange, 3 ..< 8)
    }

    func testCancelStopsDisposesAndClosesAndBlocksEverythingAfterwards() {
        let recording = trimmed(2, 8)
        recording.cancel()
        XCTAssertTrue(recording.isCancelled)
        XCTAssertEqual(recording.calls, ["stop", "dispose", "close"])
        recording.send(from: chat, via: .unknown)
        settle()
        XCTAssertEqual(handed, [])
        XCTAssertTrue(recording.trims.isEmpty)
        XCTAssertNil(recording.claimDurationLimitData())
        XCTAssertEqual(applied(recording), [false])
        XCTAssertEqual(recording.calls, ["stop", "dispose", "close"])
    }

    func testCancellingWhileTheTrimRunsDropsItsResult() {
        let recording = trimmed(2, 8)
        let result = Promise<Bool>()
        recording.trim = { _ in result.get() }
        recording.send(from: chat, via: .unknown)
        XCTAssertTrue(recording.isPreparingSubmission)
        recording.cancel()
        XCTAssertFalse(recording.isPreparingSubmission)
        result.set(.single(true))
        settle()
        XCTAssertEqual(handed, [])
        XCTAssertEqual(cleared, [])
        XCTAssertEqual(recording.calls, ["stop", "dispose", "close"])
    }

    func testNothingElseStartsWhileASendIsTrimming() {
        let recording = trimmed(2, 8)
        let result = Promise<Bool>()
        recording.trim = { _ in result.get() }
        recording.send(from: chat, via: .unknown)
        recording.send(from: chat, via: .unknown)
        XCTAssertEqual(recording.trims.count, 1)
        XCTAssertNil(recording.claimDurationLimitData())
        XCTAssertEqual(applied(recording), [false])
        XCTAssertEqual(recording.trims.count, 1)
        result.set(.single(true))
        settle()
        XCTAssertEqual(handed, ["chat"])
        XCTAssertEqual(recording.calls, ["stop", "close"])
    }

    func testAChatThatWentAwayWhileTrimmingGetsNothing() {
        let recording = trimmed(2, 8)
        let result = Promise<Bool>()
        recording.trim = { _ in result.get() }
        var gone: Chat? = Chat("gone")
        recording.send(from: gone!, via: .unknown)
        gone = nil
        result.set(.single(true))
        settle()
        XCTAssertEqual(handed, [])
        XCTAssertEqual(submission(recording), .failed)
        XCTAssertFalse(recording.isPreparingSubmission)
        XCTAssertEqual(recording.calls, [])
    }

    func testApplyingWithoutATrimJustResumes() {
        let recording = RecordingProbe(autohold: false)
        XCTAssertEqual(applied(recording), [true])
        XCTAssertEqual(recording.calls, ["resume"])
        XCTAssertTrue(recording.trims.isEmpty)
    }

    func testApplyingATrimResumesOnlyWhenTheTrimWorked() {
        for success in [true, false] {
            let recording = trimmed(2, 8)
            recording.trim = { _ in .single(success) }
            XCTAssertEqual(applied(recording), [success])
            XCTAssertEqual(recording.calls, success ? ["resume"] : [], "\(success)")
            let expected: Range<Double>? = success ? nil : 2 ..< 8
            XCTAssertEqual(recording.pendingTrimRange, expected, "\(success)")
        }
    }

    func testASecondTrimCannotStartWhileOneRuns() {
        let recording = trimmed(2, 8)
        let result = Promise<Bool>()
        recording.trim = { _ in result.get() }
        var first: [Bool] = [], second: [Bool] = []
        _ = recording.applyTrimAndResume().start(next: { first.append($0) })
        _ = recording.applyTrimAndResume().start(next: { second.append($0) })
        XCTAssertEqual(second, [false])
        recording.send(from: chat, via: .unknown)
        XCTAssertEqual(recording.trims.count, 1)
        XCTAssertFalse(recording.isPreparingSubmission)
        result.set(.single(true))
        settle()
        XCTAssertEqual(first, [true])
        XCTAssertEqual(recording.calls, ["resume"])
        XCTAssertEqual(handed, [])
    }

    func testTheRecordingCanBeClaimedOnceForTheDurationLimit() {
        let recording = RecordingProbe(autohold: false)
        XCTAssertNotNil(recording.claimDurationLimitData())
        XCTAssertTrue(recording.claimedDurationLimitData)
        XCTAssertNil(recording.claimDurationLimitData())
        recording.send(from: chat, via: .unknown)
        settle()
        XCTAssertEqual(handed, [])
        XCTAssertEqual(recording.calls, [])
    }

    func testDiscardingCancelsAndClearsTheChatState() {
        let recording = RecordingProbe(autohold: false)
        recording.discard(from: chat)
        XCTAssertTrue(recording.isCancelled)
        XCTAssertEqual(recording.calls, ["stop", "dispose", "close"])
        XCTAssertEqual(cleared, ["chat"])
        XCTAssertEqual(handed, [])
    }

    func testDiscardingWhileSendingMediaSendsTheRecordingInstead() {
        let recording = RecordingProbe(autohold: false)
        recording.discard(from: chat, sendingMedia: true)
        XCTAssertFalse(recording.isCancelled)
        XCTAssertEqual(handed, ["chat"])
        XCTAssertEqual(recording.calls, ["stop", "close"])
    }
}
