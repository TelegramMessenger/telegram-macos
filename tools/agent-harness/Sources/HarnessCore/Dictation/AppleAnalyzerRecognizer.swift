@preconcurrency import AVFoundation
import Foundation
import CoreMedia
import Speech

@available(macOS 26.0, *)
public final class AppleAnalyzerRecognizer: DictationRecognizer, @unchecked Sendable {
    public static let feedSamples = 1_920
    public static let minimumDeadline: TimeInterval = 2
    public static let prepareDeadline: TimeInterval = 15 * 60
    public static let wholeClipDeadline: TimeInterval = 2 * 60

    struct Prepared: @unchecked Sendable {
        let module: any SpeechModule
        let analyzer: SpeechAnalyzer
        let format: AVAudioFormat
    }

    public let kind: DictationEngineKind
    public var contextualStrings: [String] = []
    private let relay = DictationUpdateRelay()
    private let lock = NSLock()
    private var locale: Locale?
    public var log: ((String) -> Void)?
    private var spare: Prepared?
    private var current: Prepared?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<String, Error>?
    private var started: Task<Void, Error>?
    private var converter: AVAudioConverter?
    private var pending: [Float] = []
    private var clip: [Float] = []

    public init(kind: DictationEngineKind = .speechTranscriber) {
        self.kind = kind == .dictationTranscriber ? .dictationTranscriber : .speechTranscriber
    }

    public var onUpdate: DictationUpdateHandler? {
        get { relay.value }
        set { relay.value = newValue }
    }

    public static func isAvailable(_ kind: DictationEngineKind) -> Bool {
        kind == .dictationTranscriber ? true : SpeechTranscriber.isAvailable
    }

    public static func supportedLocales(_ kind: DictationEngineKind) async -> [Locale] {
        kind == .dictationTranscriber ? await DictationTranscriber.supportedLocales : await SpeechTranscriber.supportedLocales
    }

    public static func equivalentLocale(_ kind: DictationEngineKind, to locale: Locale) async -> Locale? {
        kind == .dictationTranscriber ? await DictationTranscriber.supportedLocale(equivalentTo: locale) : await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    }

    public static func module(_ kind: DictationEngineKind, locale: Locale) -> any SpeechModule {
        if kind == .dictationTranscriber {
            return DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence])
        }
        return SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }

    public static func pickLocale(_ kind: DictationEngineKind, preferred: String?) async -> Locale? {
        guard isAvailable(kind) else {
            return nil
        }
        let supported = await supportedLocales(kind)
        return DictationLocalePicker.pick(preferred: preferred, supported: supported, equivalent: await equivalentLocale(kind, to: .current))
    }

    public func prepare(locale: Locale) async throws {
        guard Self.isAvailable(kind) else {
            throw DictationRecognitionError.unavailable(DictationEnginePlan.appleUnavailable)
        }
        lock.withLock { self.locale = locale }
        do {
            let prepared = try await Self.bounded(Self.prepareDeadline) { [self] in
                try await makePrepared(locale: locale)
            }
            lock.withLock { spare = prepared }
        } catch let error as DictationRecognitionError {
            throw error
        } catch {
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                throw DictationRecognitionError.permissionUndetermined
            }
            throw DictationRecognitionError.failed(error.localizedDescription)
        }
    }

    func makePrepared(locale: Locale) async throws -> Prepared {
        let module = Self.module(kind, locale: locale)
        guard await AssetInventory.status(forModules: [module]) == .installed else {
            throw DictationRecognitionError.unavailable("The speech model isn't downloaded yet.")//TODOLANG
        }
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: DictationResampler.canonical) ?? DictationResampler.canonical
        let analyzer = SpeechAnalyzer(modules: [module], options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .lingering))
        let terms = contextualStrings
        if !terms.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = terms
            try await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)
        return Prepared(module: module, analyzer: analyzer, format: format)
    }

    static func collect(_ module: any SpeechModule, relay: DictationUpdateRelay? = nil) async throws -> String {
        var transcript = DictationRangeTranscript()
        if let transcriber = module as? SpeechTranscriber {
            for try await result in transcriber.results {
                transcript.add(String(result.text.characters), start: result.range.start.seconds, end: CMTimeRangeGetEnd(result.range).seconds, final: result.isFinal, confidence: confidence(of: result.text))
                relay?.send(transcript.update)
            }
        } else if let transcriber = module as? DictationTranscriber {
            for try await result in transcriber.results {
                transcript.add(String(result.text.characters), start: result.range.start.seconds, end: CMTimeRangeGetEnd(result.range).seconds, final: result.isFinal, confidence: confidence(of: result.text))
                relay?.send(transcript.update)
            }
        }
        return transcript.text
    }

    static func confidence(of text: AttributedString) -> Double? {
        var values: [Double] = []
        for run in text.runs {
            if let value = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] {
                values.append(value)
            }
        }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    public func begin() {
        let prepared = lock.withLock { () -> Prepared? in
            let prepared = spare
            spare = nil
            return prepared
        }
        guard let prepared else {
            return
        }
        let (inputs, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let module = prepared.module
        let relay = relay
        let results = Task { try await Self.collect(module, relay: relay) }
        let analyzer = prepared.analyzer
        let started = Task { try await analyzer.start(inputSequence: inputs) }
        let converter = prepared.format == DictationResampler.canonical ? nil : AVAudioConverter(from: DictationResampler.canonical, to: prepared.format)
        lock.withLock {
            current = prepared
            self.continuation = continuation
            self.results = results
            self.started = started
            self.converter = converter
            pending = []
            clip = []
        }
    }

    public func append(_ samples: [Float]) {
        let chunk: [Float]? = lock.withLock {
            clip += samples
            pending += samples
            guard pending.count >= Self.feedSamples else {
                return nil
            }
            let chunk = pending
            pending = []
            return chunk
        }
        if let chunk {
            feed(chunk)
        }
    }

    private func feed(_ samples: [Float]) {
        let (continuation, converter, format) = lock.withLock { (self.continuation, self.converter, current?.format) }
        guard let continuation, let format, let buffer = Self.buffer(samples, format: DictationResampler.canonical) else {
            return
        }
        guard let converter else {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        let ratio = format.sampleRate / DictationResampler.canonical.sampleRate
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(samples.count) * ratio) + 64) else {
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
        if error == nil, output.frameLength > 0 {
            continuation.yield(AnalyzerInput(buffer: output))
        }
    }

    static func buffer(_ samples: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        return buffer
    }

    public func finish() async throws -> String {
        let rest: [Float] = lock.withLock {
            let rest = pending
            pending = []
            return rest
        }
        feed(rest)
        let (prepared, continuation, results, started, clip, locale) = lock.withLock { (current, self.continuation, self.results, self.started, self.clip, self.locale) }
        defer {
            reset()
            prepareSpare()
        }
        guard let prepared, let continuation, let results else {
            throw DictationRecognitionError.unavailable(DictationEnginePlan.appleUnavailable)
        }
        continuation.finish()
        let deadline = max(Self.minimumDeadline, 0.15 * Double(clip.count) / DictationAudioFormat.sampleRate)
        let analyzer = prepared.analyzer
        let streamed = await Self.withDeadline(deadline) {
            try await started?.value
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            return try await results.value
        } onTimeout: {
            await analyzer.cancelAndFinishNow()
            results.cancel()
        }
        let seconds = String(format: "%.1f", Double(clip.count) / DictationAudioFormat.sampleRate)
        let name = locale?.identifier(.bcp47) ?? "-"
        switch streamed {
        case .success(let text)?:
            log?("dictation \(name) finished streaming: \(text.count) characters from a \(seconds) s clip")
            return text
        case .failure(let error)?:
            log?("dictation \(name) failed while finishing: \(HarnessMessage.diagnostic(error))")
            throw DictationRecognitionError.failed(error.localizedDescription)
        case nil:
            guard let locale else {
                throw DictationRecognitionError.timedOut
            }
            log?("dictation \(name) gave no final result within \(String(format: "%.1f", deadline)) s; rerunning the \(seconds) s clip")
            let text = try await Self.bounded(Self.wholeClipDeadline) { [self] in
                try await transcribeWhole(clip, locale: locale)
            }
            log?("dictation \(name) rerun: \(text.count) characters")
            return text
        }
    }

    static func bounded<T: Sendable>(_ seconds: TimeInterval, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        switch await withDeadline(seconds, operation, onTimeout: {}) {
        case .success(let value)?:
            return value
        case .failure(let error)?:
            throw error
        case nil:
            throw DictationRecognitionError.timedOut
        }
    }

    func transcribeWhole(_ samples: [Float], locale: Locale) async throws -> String {
        let prepared = try await makePrepared(locale: locale)
        let canonical = Self.buffer(samples, format: DictationResampler.canonical)
        guard let canonical else {
            return ""
        }
        let buffer: AVAudioPCMBuffer
        if prepared.format == DictationResampler.canonical {
            buffer = canonical
        } else {
            guard let converter = AVAudioConverter(from: DictationResampler.canonical, to: prepared.format), let output = AVAudioPCMBuffer(pcmFormat: prepared.format, frameCapacity: AVAudioFrameCount(Double(samples.count) * prepared.format.sampleRate / DictationAudioFormat.sampleRate) + 64) else {
                throw DictationRecognitionError.timedOut
            }
            var supplied = false
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if supplied {
                    status.pointee = .endOfStream
                    return nil
                }
                supplied = true
                status.pointee = .haveData
                return canonical
            }
            buffer = output
        }
        let module = prepared.module
        let results = Task { try await Self.collect(module) }
        let input = AsyncStream<AnalyzerInput> { continuation in
            continuation.yield(AnalyzerInput(buffer: buffer))
            continuation.finish()
        }
        do {
            if let end = try await prepared.analyzer.analyzeSequence(input) {
                try await prepared.analyzer.finalizeAndFinish(through: end)
            } else {
                await prepared.analyzer.cancelAndFinishNow()
            }
            return try await results.value
        } catch {
            results.cancel()
            await prepared.analyzer.cancelAndFinishNow()
            throw DictationRecognitionError.failed(error.localizedDescription)
        }
    }

    public func cancel() async {
        let (prepared, continuation, results) = lock.withLock { (current, self.continuation, self.results) }
        continuation?.finish()
        if let prepared {
            await prepared.analyzer.cancelAndFinishNow()
        }
        results?.cancel()
        reset()
        prepareSpare()
    }

    private func reset() {
        lock.withLock {
            current = nil
            continuation = nil
            results = nil
            started = nil
            converter = nil
            pending = []
            clip = []
        }
    }

    private func prepareSpare() {
        guard let locale = lock.withLock({ self.locale }), lock.withLock({ spare == nil }) else {
            return
        }
        Task.detached(priority: .utility) { [weak self] in
            guard let self, let prepared = try? await self.makePrepared(locale: locale) else {
                return
            }
            self.lock.withLock {
                if self.spare == nil {
                    self.spare = prepared
                }
            }
        }
    }

    static func withDeadline<T: Sendable>(_ seconds: TimeInterval, _ operation: @escaping @Sendable () async throws -> T, onTimeout: @escaping @Sendable () async -> Void) async -> Result<T, Error>? {
        let box = DeadlineBox<T>()
        return await withCheckedContinuation { continuation in
            box.install(continuation)
            Task {
                do {
                    box.resolve(.success(try await operation()))
                } catch {
                    box.resolve(.failure(error))
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
                if box.resolve(nil) {
                    await onTimeout()
                }
            }
        }
    }
}

final class DeadlineBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Result<T, Error>?, Never>?

    func install(_ continuation: CheckedContinuation<Result<T, Error>?, Never>) {
        lock.withLock { self.continuation = continuation }
    }

    @discardableResult
    func resolve(_ value: Result<T, Error>?) -> Bool {
        let continuation: CheckedContinuation<Result<T, Error>?, Never>? = lock.withLock {
            let continuation = self.continuation
            self.continuation = nil
            return continuation
        }
        continuation?.resume(returning: value)
        return continuation != nil
    }
}
