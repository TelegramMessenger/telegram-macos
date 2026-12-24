import Foundation
import SwiftSignalKit
import XCTest
@testable import ChatDictation

final class ChatRecordedAudioNativeTranscriptionTests: XCTestCase {
    func testNativeAdapterLifecycle() {
        let engine = RecordedAudioTestEngine()
        var values: [String] = []
        let disposable = nativeRecordedAudioTranscription { $0(.success(engine)) }.start(next: { values.append($0) })
        XCTAssertEqual(engine.startCount, 1)
        engine.onTranscript?("Partial")
        XCTAssertTrue(values.isEmpty)
        engine.onTranscript?("Final native transcript")
        engine.onFinish?(nil)
        XCTAssertEqual(values, ["Final native transcript"])
        XCTAssertEqual(engine.cancelCount, 1)
        disposable.dispose()

        let cancelled = RecordedAudioTestEngine()
        var staleValues: [String] = []
        let cancelDisposable = nativeRecordedAudioTranscription { $0(.success(cancelled)) }.start(next: { staleValues.append($0) })
        let lateTranscript = cancelled.onTranscript
        let lateFinish = cancelled.onFinish
        cancelDisposable.dispose()
        lateTranscript?("Stale")
        lateFinish?(nil)
        XCTAssertEqual(cancelled.cancelCount, 1)
        XCTAssertTrue(staleValues.isEmpty)

        var prepared: ((Result<ChatDictationEngine, ChatDictationError>) -> Void)?
        let lateEngine = RecordedAudioTestEngine()
        nativeRecordedAudioTranscription { prepared = $0 }.start().dispose()
        prepared?(.success(lateEngine))
        XCTAssertEqual(lateEngine.startCount, 0)
        XCTAssertEqual(lateEngine.cancelCount, 1)

        let emptyEngine = RecordedAudioTestEngine()
        var emptyError: ChatDictationError?
        let emptyDisposable = nativeRecordedAudioTranscription { $0(.success(emptyEngine)) }.start(error: { emptyError = $0 })
        emptyEngine.onFinish?(nil)
        XCTAssertEqual(emptyError, .failed)
        emptyDisposable.dispose()
    }
}

private final class RecordedAudioTestEngine: ChatDictationEngine {
    var onTranscript: ((String) -> Void)?
    var onLevel: ((CGFloat) -> Void)?
    var onFinish: ((ChatDictationError?) -> Void)?
    var startCount = 0
    var cancelCount = 0
    func start() { startCount += 1 }
    func stop() {}
    func cancel() { cancelCount += 1 }
}
