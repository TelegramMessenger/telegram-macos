import XCTest
import AppAnalytics
import InputDataUI
import LoomAppKit
import LoomCore
import SwiftSignalKit
@testable import TelegramCore
@testable import ChatInputPanel
@testable import ChatUI

final class ChatRecordedAudioTranscriptionTests: XCTestCase {
    private func run(
        native: (() -> Signal<String, ChatDictationError>)?,
        server: Signal<String, AudioFileTranscriptionError> = .single("Server"),
        secret: Bool = false
    ) -> (text: String?, error: ChatRecordedAudioTranscriptionError?, serverCalls: Int) {
        var serverCalls = 0
        var text: String?
        var error: ChatRecordedAudioTranscriptionError?
        let disposable = transcribeRecordedAudio(native: native, server: {
            serverCalls += 1
            return server
        }, isSecretChat: secret).start(next: { text = $0 }, error: { error = $0 })
        disposable.dispose()
        return (text, error, serverCalls)
    }

    func testRoutingAndFallbackPolicies() {
        var nativeCalls = 0
        let nativeOk = run(native: { nativeCalls += 1; return .single("Native text") })
        XCTAssertEqual(nativeCalls, 1)
        XCTAssertEqual(nativeOk.serverCalls, 0)
        XCTAssertEqual(nativeOk.text, "Native text")

        let older = run(native: nil, server: .single("Older system text"))
        XCTAssertEqual(older.serverCalls, 1)
        XCTAssertEqual(older.text, "Older system text")

        let fallbacks: [Signal<String, ChatDictationError>] = [.fail(.unavailable), .fail(.unsupportedLanguage), .fail(.failed), .single(" \n"), .complete()]
        for signal in fallbacks {
            let result = run(native: { signal }, server: .single("Fallback"))
            XCTAssertEqual(result.serverCalls, 1)
            XCTAssertEqual(result.text, "Fallback")
        }

        let pipe = ValuePipe<String>()
        var asyncValues: [String] = []
        let asyncDisposable = transcribeRecordedAudio(native: { .fail(.unavailable) }, server: { pipe.signal() |> castError(AudioFileTranscriptionError.self) }, isSecretChat: false).start(next: { asyncValues.append($0) })
        pipe.putNext("Asynchronous fallback")
        XCTAssertEqual(asyncValues, ["Asynchronous fallback"])
        asyncDisposable.dispose()
    }

    func testSecurityAndErrorBoundaries() {
        for error: ChatDictationError in [.speechDenied, .microphoneDenied] {
            let result = run(native: { .fail(error) }, server: .single("Unexpected upload"))
            XCTAssertEqual(result.serverCalls, 0)
            XCTAssertEqual(result.error, .native(error))
        }

        let secretFailures: [(() -> Signal<String, ChatDictationError>)?] = [nil, { .fail(.unavailable) }, { .fail(.failed) }, { .fail(.unsupportedLanguage) }]
        for native in secretFailures {
            let result = run(native: native, server: .single("Unexpected upload"), secret: true)
            XCTAssertEqual(result.serverCalls, 0)
            XCTAssertNotNil(result.error)
        }

        for error: AudioFileTranscriptionError in [.premiumRequired, .limitExceeded(60), .tooBig, .invalidAudio, .tooLong, .timedOut, .failed] {
            XCTAssertEqual(run(native: { .fail(.unavailable) }, server: .fail(error)).error, .server(error))
        }
        for server: Signal<String, AudioFileTranscriptionError> in [.single(" "), .complete()] {
            XCTAssertEqual(run(native: nil, server: server).error, .server(.failed))
        }

        XCTAssertTrue(ChatRecordedAudioTranscriptionPolicy.canTranscribe(nativeAvailable: false, isSecretChat: false))
        XCTAssertFalse(ChatRecordedAudioTranscriptionPolicy.canTranscribe(nativeAvailable: false, isSecretChat: true))
        XCTAssertFalse(ChatRecordedAudioTranscriptionPolicy.showsRecorderButton(nativeAvailable: false, isPaused: false, isSecretChat: false))
        XCTAssertTrue(ChatRecordedAudioTranscriptionPolicy.showsRecorderButton(nativeAvailable: false, isPaused: true, isSecretChat: false))
        XCTAssertFalse(ChatRecordedAudioTranscriptionPolicy.showsRecorderButton(nativeAvailable: false, isPaused: true, isSecretChat: true))
        XCTAssertTrue(ChatRecordedAudioTranscriptionPolicy.showsRecorderButton(nativeAvailable: true, isPaused: false, isSecretChat: true))
    }

    func testEveryFailureShowsOneNoticeAndSuccessOrDisposalShowsNone() {
        let provider = LoomAsk.presentProvider, window = Window(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        var specs: [LoomRecord] = []
        applyMacEnglishStrings()
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in if case let .record(spec) = spec { specs.append(spec) } }
        defer { LoomAsk.presentProvider = provider; applyMacEnglishStrings([:]) }
        func deliver(_ signal: Signal<String, ChatRecordedAudioTranscriptionError>, disposing: Bool = false) -> [String?] {
            specs = []
            let disposable = deliverRecordedAudioTranscription(signal, cancelled: {}).start(error: { ChatTranscriptionNotice($0).show(for: window, analyticsContext: Analytics.shared.unresolvedContext()) })
            if disposing { disposable.dispose() }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            return specs.map { $0["text"]?.asString }
        }
        let failed = "Audio transcription failed. Please try again.", invalid = "This audio could not be transcribed. Use a recording between 1 second and 30 minutes.", unavailable = "Speech recognition is not available right now. Please try again later."
        let server: [(AudioFileTranscriptionError, String)] = [(.premiumRequired, "Your free transcriptions have been used. Telegram Premium is required to transcribe more audio."),
            (.limitExceeded(1), "Too many transcription requests. Try again in 1 second."), (.limitExceeded(60), "Too many transcription requests. Try again in 60 seconds."),
            (.tooBig, "The audio is too large to transcribe. Trim the recording to less than 1 MB."), (.tooLong, "The audio is too long to transcribe. Trim the recording to 30 minutes or less."),
            (.invalidAudio, invalid), (.inputFileInvalid, invalid), (.failed, failed), (.generic, failed), (.timedOut, failed)]
        for (error, text) in server { XCTAssertEqual(deliver(.fail(.server(error))), [text], "\(error)") }
        let native: [(ChatDictationError, String)] = [(.unavailable, unavailable), (.failed, unavailable), (.unsupportedLanguage, "Dictation is not available for your current input language.")]
        for (error, text) in native { XCTAssertEqual(deliver(.fail(.native(error))), [text], "\(error)") }
        for error in [ChatDictationError.microphoneDenied, .speechDenied] {
            XCTAssertEqual(deliver(.fail(.native(error))).count, 1); XCTAssertEqual(specs.first?["third"]?.asString, "Settings")
        }
        XCTAssertEqual(deliver(.single("Ready")), [])
        XCTAssertEqual(deliver(.fail(.server(.failed)) |> delay(0.01, queue: .mainQueue()), disposing: true), [])
    }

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

    func testDeliveryCancellationAndFinalServerTranscript() {
        let pipe = ValuePipe<String>()
        let delivered = expectation(description: "final result delivered")
        var cancels = 0
        var disposable: Disposable?
        disposable = deliverRecordedAudioTranscription(pipe.signal() |> castError(ChatRecordedAudioTranscriptionError.self), cancelled: { cancels += 1 }).start(next: { value in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(value, "Ready")
            disposable?.dispose()
            delivered.fulfill()
        })
        DispatchQueue.global().async { pipe.putNext("Ready") }
        wait(for: [delivered], timeout: 3)
        XCTAssertEqual(cancels, 0)

        let engine = RecordedAudioTestEngine()
        var serverCalls = 0
        var cancelCount = 0
        let signal = transcribeRecordedAudio(native: { nativeRecordedAudioTranscription { $0(.success(engine)) } }, server: { serverCalls += 1; return .single("Unexpected") }, isSecretChat: false)
        let active = deliverRecordedAudioTranscription(signal, cancelled: { cancelCount += 1 }).start()
        active.dispose()
        active.dispose()
        XCTAssertEqual(cancelCount, 1)
        XCTAssertEqual(engine.cancelCount, 1)
        XCTAssertEqual(serverCalls, 0)

        let serverPipe = ValuePipe<AudioFileTranscription>()
        var finalValues: [String] = []
        let finalDisposable = finalRecordedAudioTranscript(serverPipe.signal() |> castError(AudioFileTranscriptionError.self)).start(next: { finalValues.append($0) })
        serverPipe.putNext(.init(id: 1, text: "Partial", isPending: true))
        XCTAssertTrue(finalValues.isEmpty)
        serverPipe.putNext(.init(id: 1, text: "Final", isPending: false))
        XCTAssertEqual(finalValues, ["Final"])
        finalDisposable.dispose()

        let timeoutPipe = ValuePipe<AudioFileTranscription>()
        let timedOut = expectation(description: "pending timeout")
        var timeoutError: AudioFileTranscriptionError?
        let timeoutDisposable = finalRecordedAudioTranscript(timeoutPipe.signal() |> castError(AudioFileTranscriptionError.self), timeout: 0.03).start(next: { _ in
            XCTFail("Pending result must not reach composer")
        }, error: {
            timeoutError = $0
            timedOut.fulfill()
        })
        timeoutPipe.putNext(.init(id: 1, text: "Partial", isPending: true))
        wait(for: [timedOut], timeout: 3)
        XCTAssertEqual(timeoutError, .timedOut)
        timeoutDisposable.dispose()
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
