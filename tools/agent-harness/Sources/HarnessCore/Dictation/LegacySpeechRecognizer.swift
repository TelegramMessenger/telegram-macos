import AVFoundation
import Foundation
import Speech

public final class LegacySpeechRecognizer: DictationRecognizer, @unchecked Sendable {
    public static let noSpeechCode = 1110
    public static let assistantDomain = "kAFAssistantErrorDomain"
    public static let finalWait: TimeInterval = 10
    public static let dictationOff = "Turn on Dictation in System Settings › Keyboard for transcripts."//TODOLANG

    public let kind = DictationEngineKind.speechRecognizer
    public var contextualStrings: [String] = []
    private let relay = DictationUpdateRelay()
    private let lock = NSLock()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var resampler: AVAudioConverter?
    private var latest: String?
    private var outcome: Result<String, DictationRecognitionError>?
    private var waiter: CheckedContinuation<Result<String, DictationRecognitionError>, Never>?

    public init() {
    }

    public var onUpdate: DictationUpdateHandler? {
        get { relay.value }
        set { relay.value = newValue }
    }

    public static func update(text: String, confidences: [Float], final: Bool) -> DictationTranscriptUpdate {
        let values = confidences.map(Double.init).filter { $0 > 0 }
        let confidence = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        let cleaned = DictationText.clean(text)
        return DictationTranscriptUpdate(committed: final ? cleaned : "", volatile: final ? "" : cleaned, confidence: confidence)
    }

    public static func supportedLocales() -> [Locale] {
        Array(SFSpeechRecognizer.supportedLocales())
    }

    public static func readiness(locale: Locale) -> DictationEngineReadiness {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            break
        case .notDetermined, .denied, .restricted:
            return .needsPermission
        @unknown default:
            return .needsPermission
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            return .unsupported(dictationOff)
        }
        return .ready
    }

    public static func isNoSpeech(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == assistantDomain && error.code == noSpeechCode
    }

    public static func probe(locale: Locale) async -> Bool {
        let recognizer = LegacySpeechRecognizer()
        do {
            try await recognizer.prepare(locale: locale)
        } catch {
            return false
        }
        recognizer.begin()
        recognizer.append([Float](repeating: 0, count: 8_000))
        do {
            _ = try await recognizer.finish()
            return true
        } catch DictationRecognitionError.noSpeech {
            return true
        } catch {
            return false
        }
    }

    public func prepare(locale: Locale) async throws {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            break
        case .notDetermined:
            throw DictationRecognitionError.permissionUndetermined
        default:
            throw DictationRecognitionError.unavailable("Speech Recognition is off. Turn it on in System Settings › Privacy & Security.")//TODOLANG
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw DictationRecognitionError.unavailable(Self.dictationOff)
        }
        recognizer.queue = OperationQueue()
        lock.withLock { self.recognizer = recognizer }
    }

    public func begin() {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = contextualStrings
        let native = request.nativeAudioFormat
        let converter = native == DictationResampler.canonical ? nil : AVAudioConverter(from: DictationResampler.canonical, to: native)
        lock.withLock {
            self.request = request
            self.resampler = converter
            latest = nil
            outcome = nil
        }
        guard let recognizer = lock.withLock({ self.recognizer }) else {
            resolve(.failure(.unavailable(Self.dictationOff)))
            return
        }
        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else {
                return
            }
            if let result {
                let text = result.bestTranscription.formattedString
                self.lock.withLock { self.latest = text }
                self.relay.send(Self.update(text: text, confidences: result.bestTranscription.segments.map(\.confidence), final: result.isFinal))
                if result.isFinal {
                    self.resolve(.success(text))
                    return
                }
            }
            if let error {
                self.resolve(.failure(Self.isNoSpeech(error) ? .noSpeech : .failed(error.localizedDescription)))
            }
        }
        lock.withLock { self.task = task }
    }

    public func append(_ samples: [Float]) {
        guard !samples.isEmpty, let request = lock.withLock({ self.request }) else {
            return
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: DictationResampler.canonical, frameCapacity: AVAudioFrameCount(samples.count)), let channel = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        guard let converter = lock.withLock({ resampler }) else {
            request.append(buffer)
            return
        }
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount(Double(samples.count) * ratio) + 64) else {
            return
        }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil {
            request.append(output)
        }
    }

    public func finish() async throws -> String {
        lock.withLock { request }?.endAudio()
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<String, DictationRecognitionError>, Never>) in
            let ready: Result<String, DictationRecognitionError>? = lock.withLock {
                if let outcome {
                    return outcome
                }
                waiter = continuation
                return nil
            }
            if let ready {
                continuation.resume(returning: ready)
                return
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + Self.finalWait) { [weak self] in
                guard let self else {
                    return
                }
                let partial = self.lock.withLock { self.latest }
                self.lock.withLock { self.task }?.cancel()
                self.resolve(partial.map { .success($0) } ?? .failure(.timedOut))
            }
        }
        lock.withLock {
            task = nil
            request = nil
        }
        return try DictationText.clean(result.get())
    }

    public func cancel() async {
        let task = lock.withLock { self.task }
        task?.cancel()
        resolve(.failure(.failed("cancelled")))
    }

    private func resolve(_ result: Result<String, DictationRecognitionError>) {
        let waiter: CheckedContinuation<Result<String, DictationRecognitionError>, Never>? = lock.withLock {
            guard outcome == nil else {
                return nil
            }
            outcome = result
            let waiter = self.waiter
            self.waiter = nil
            return waiter
        }
        waiter?.resume(returning: result)
    }
}
