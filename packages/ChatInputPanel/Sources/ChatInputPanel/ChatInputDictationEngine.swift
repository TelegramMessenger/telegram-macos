import Foundation
import Speech
import SwiftSignalKit
import OnDeviceSpeech

public enum ChatDictationError: String, Error { case microphoneDenied, speechDenied, unsupportedLanguage, unavailable, failed }

public protocol ChatDictationEngine: AnyObject {
    var onTranscript: ((String) -> Void)? { get set }
    var onLevel: ((CGFloat) -> Void)? { get set }
    var onFinish: ((ChatDictationError?) -> Void)? { get set }
    func start()
    func stop()
    func cancel()
}

private protocol ChatDictationRecognizer: ChatDictationCandidate {
    func start(inputFormat: AVAudioFormat)
    func append(_ buffer: AVAudioPCMBuffer)
    func finishInput()
    func releaseInput(cancelled: Bool)
}

private extension ChatDictationRecognizer {
    func finishAudio() {
        guard !ended, !stopping else { return }
        stopping = true
        finishInput()
    }

    func cancel() { end(failed: false, cancelled: true) }

    func end(failed: Bool, cancelled: Bool = false) {
        guard !ended else { return }
        ended = true
        releaseInput(cancelled: cancelled)
        if !cancelled { session?.ended(self, failed: failed && committed.isEmpty && partial.isEmpty) }
        session = nil
    }
}

@available(macOS 10.15, *)
func requestSpeechRecognitionPermission() -> Signal<Bool, NoError> {
    Signal { subscriber in
        func resolved(_ status: SFSpeechRecognizerAuthorizationStatus) {
            subscriber.putNext(status == .authorized)
            subscriber.putCompletion()
        }
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined { SFSpeechRecognizer.requestAuthorization(resolved) } else { resolved(status) }
        return EmptyDisposable
    } |> deliverOnMainQueue
}

private struct DictationTransfer<T>: @unchecked Sendable {
    let value: T
}

private class ChatDictationCandidate: NSObject {
    weak var session: ChatDictationSession?
    var priority = 0
    var text = ""
    var committed = "", partial = ""
    var stopping = false, ended = false
    var stability = ChatInputDictationStability()
    var confidence: Double?
    var transcript: String { ChatInputDictationText.join(committed, partial) }

    func commitPartial() {
        committed = transcript
        partial = ""
    }

    var score: Double { ChatInputDictationText.score(stability: stability.value, confidence: confidence, priority: priority) }
}

private final class ChatDictationSession: ChatDictationEngine {
    var onTranscript: ((String) -> Void)?
    var onLevel: ((CGFloat) -> Void)? { didSet { source.onLevel = onLevel } }
    var onFinish: ((ChatDictationError?) -> Void)?

    private static let decisionDelay: CFTimeInterval = 1.5
    private static let forcedDecisionDelay: CFTimeInterval = 3.0
    private static let decisionMargin: Double = 0.12

    private let source: ChatDictationRecordingSource
    private let lock = NSLock()
    private var feeding: [ChatDictationRecognizer] = []
    private var fedFrames: AVAudioFramePosition = 0
    private var audioFinished = false
    private var candidates: [ChatDictationRecognizer]
    private var best: ChatDictationRecognizer? { candidates.filter { !$0.text.isEmpty }.max { $0.score < $1.score } }
    private var leader: ChatDictationRecognizer
    private var winner: ChatDictationRecognizer?
    private var speechStart: CFTimeInterval?
    private var stopping = false, finished = false
    private var timeout: DispatchWorkItem?

    init(recognizers: [ChatDictationRecognizer], source: ChatDictationRecordingSource) {
        precondition(!recognizers.isEmpty)
        self.source = source
        self.candidates = recognizers
        self.leader = candidates[0]
        if candidates.count == 1 { self.winner = candidates[0] }
    }

    func start() {
        let format = source.inputFormat
        for (priority, candidate) in candidates.enumerated() {
            candidate.session = self
            candidate.priority = priority
        }
        lock.withLock { feeding = candidates }
        for candidate in candidates { candidate.start(inputFormat: format) }
        source.onEnded = { [weak self] in self?.stop() }
        source.start { [weak self] buffer in self?.feed(buffer) }
    }

    private func feed(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let feeding = self.feeding
        fedFrames += AVAudioFramePosition(buffer.frameLength)
        lock.unlock()
        for recognizer in feeding { recognizer.append(buffer) }
    }

    func update(_ candidate: ChatDictationRecognizer, text: String, confidence: Double?) {
        guard !finished else { return }
        if let winner {
            if winner === candidate {
                candidate.text = text
                onTranscript?(text)
            }
            return
        }
        candidate.stability.update(previous: candidate.text, current: text)
        candidate.text = text
        if let confidence {
            candidate.confidence = candidate.confidence.map { $0 * 0.6 + confidence * 0.4 } ?? confidence
        }
        if speechStart == nil, !text.isEmpty { speechStart = ProcessInfo.processInfo.systemUptime }
        let previousLeader = leader
        if let best { leader = best }
        if leader !== previousLeader || candidate === leader { onTranscript?(leader.text) }

        evaluate()
    }

    private func evaluate() {
        guard winner == nil, let speechStart, candidates.count > 1 else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - speechStart
        guard elapsed >= ChatDictationSession.decisionDelay else { return }
        let others = candidates.filter { $0 !== leader }
        let runnerUp = others.map(\.score).max() ?? 0
        if leader.score - runnerUp >= ChatDictationSession.decisionMargin || elapsed >= ChatDictationSession.forcedDecisionDelay {
            decide(leader)
        }
    }

    private func decide(_ chosen: ChatDictationRecognizer) {
        guard winner == nil else { return }
        winner = chosen
        leader = chosen
        let losers = candidates.filter { $0 !== chosen }
        candidates = [chosen]
        lock.withLock { feeding = [chosen] }
        for loser in losers { loser.cancel() }
        onTranscript?(chosen.text)
    }

    func ended(_ candidate: ChatDictationRecognizer, failed: Bool) {
        guard !finished else { return }
        if winner === candidate {
            finish(failed && !stopping && candidate.text.isEmpty ? .failed : nil)
            return
        }
        guard winner == nil else { return }
        if audioFinished {
            guard candidates.allSatisfy({ $0.ended }) else { return }
            if let best { decide(best) }
            finish(nil)
            return
        }
        candidates.removeAll { $0 === candidate }
        if let remaining = candidates.first { decide(remaining) } else { finish(failed ? .failed : nil) }
    }

    func stop() {
        guard !finished, !stopping else { return }
        stopping = true
        source.finish { [weak self] in self?.finishAudio() }
    }

    private func finishAudio() {
        guard !finished, !audioFinished else { return }
        audioFinished = true
        for candidate in candidates { candidate.finishAudio() }
        let seconds = lock.withLock { Double(fedFrames) / source.inputFormat.sampleRate }
        let timeout = DispatchWorkItem { [weak self] in self?.finish(nil) }
        self.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0 + min(60.0, seconds * 0.25), execute: timeout)
    }

    func cancel() {
        onFinish = nil
        finish(nil)
    }

    private func finish(_ error: ChatDictationError?) {
        guard !finished else { return }
        finished = true
        let completion = onFinish
        onFinish = nil
        onTranscript = nil
        teardown()
        completion?(error)
    }

    private func teardown() {
        timeout?.cancel()
        timeout = nil
        source.onLevel = nil
        source.onEnded = nil
        source.stop()
        lock.withLock { feeding = [] }
        for candidate in candidates { candidate.cancel() }
    }
}

@available(macOS 10.15, *)
enum ChatDictationEngineFactory {
    static var supportedIdentifiers: [String] { SFSpeechRecognizer.supportedLocales().map(\.identifier) }

    static func resolveSelection(_ selection: String) -> String? {
        return ChatInputDictationText.resolveLanguage([selection], preferred: systemPreferences, supported: supportedIdentifiers)
    }

    static var systemPreferences: [String] { Locale.preferredLanguages + [Locale.current.identifier] }

    static func automaticPreferences(chatLanguage: String?, suggestedLanguages: [String] = []) -> [String] {
        return suggestedLanguages + ChatInputDictationText.preferences(chatLanguage: chatLanguage, system: systemPreferences)
    }

    static func make(selection: String?, chatLanguage: String?, suggestedLanguages: [String] = [], requiresOnDevice: Bool, source: ChatDictationRecordingSource, completion: @escaping (Result<ChatDictationEngine, ChatDictationError>) -> Void) {
        let identifiers: [String]
        switch plan(selection: selection, chatLanguage: chatLanguage, suggestedLanguages: suggestedLanguages, requiresOnDevice: requiresOnDevice) {
        case let .success(value): identifiers = value
        case let .failure(error):
            completion(.failure(error))
            return
        }
        if #available(macOS 26.0, *) {
            let sourceBox = DictationTransfer(value: source)
            Task {
                var recognizers: [ChatDictationRecognizer] = []
                for identifier in identifiers {
                    if let analyzer = await ChatDictationAnalyzerRecognizer.make(identifier: identifier) {
                        recognizers.append(analyzer)
                    } else if let recognizer = makeRecognizer(identifier: identifier, requiresOnDevice: requiresOnDevice || !recognizers.isEmpty) {
                        recognizers.append(recognizer)
                    }
                    if recognizers.count == 2 { break }
                }
                let box = DictationTransfer(value: recognizers)
                DispatchQueue.main.async {
                    let result = box.value
                    completion(result.isEmpty ? .failure(.unavailable) : .success(ChatDictationSession(recognizers: result, source: sourceBox.value)))
                }
            }
        } else {
            let recognizers = identifiers.compactMap { makeRecognizer(identifier: $0, requiresOnDevice: requiresOnDevice) }
            completion(recognizers.isEmpty ? .failure(.unavailable) : .success(ChatDictationSession(recognizers: recognizers, source: source)))
        }
    }

    private static func plan(selection: String?, chatLanguage: String?, suggestedLanguages: [String] = [], requiresOnDevice: Bool) -> Result<[String], ChatDictationError> {
        if let selection {
            guard let identifier = resolveSelection(selection) else { return .failure(.unsupportedLanguage) }
            return .success([identifier])
        }
        let candidates = ChatInputDictationText.automaticLocales(preferred: automaticPreferences(chatLanguage: chatLanguage, suggestedLanguages: suggestedLanguages), supported: supportedIdentifiers, limit: 4)
        guard !candidates.isEmpty else { return .failure(.unsupportedLanguage) }
        if #available(macOS 26.0, *) { return .success(candidates) }
        let chosen = automaticIdentifiers(candidates: candidates, requiresOnDevice: requiresOnDevice)
        return chosen.isEmpty ? .failure(.unavailable) : .success(chosen)
    }

    static func automaticIdentifiers(candidates: [String], requiresOnDevice: Bool) -> [String] {
        var chosen: [String] = []
        for identifier in candidates {
            if available(identifier, requiresOnDevice: requiresOnDevice || !chosen.isEmpty) != nil {
                chosen.append(identifier)
                if chosen.count == 2 { break }
            }
        }
        return chosen
    }

    private static func available(_ id: String, requiresOnDevice: Bool) -> SFSpeechRecognizer? {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: id)), recognizer.isAvailable,
              !requiresOnDevice || recognizer.supportsOnDeviceRecognition else { return nil }
        return recognizer
    }

    private static func makeRecognizer(identifier: String, requiresOnDevice: Bool) -> ChatDictationRecognizer? {
        available(identifier, requiresOnDevice: requiresOnDevice).map(ChatDictationSFRecognizer.init(recognizer:))
    }
}

@available(macOS 10.15, *)
private final class ChatDictationSFRecognizer: ChatDictationCandidate, ChatDictationRecognizer, SFSpeechRecognizerDelegate {
    private let recognizer: SFSpeechRecognizer
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var lastRestart: CFTimeInterval = 0
    private var sampleRate: Double = 0
    private var appendedFrames: AVAudioFramePosition = 0
    private var rotating = false
    private var held: [AVAudioPCMBuffer] = []
    private static let requestLimit: Double = 50

    init(recognizer: SFSpeechRecognizer) {
        self.recognizer = recognizer
        super.init()
        recognizer.delegate = self
        recognizer.queue = .main
    }

    func start(inputFormat: AVAudioFormat) {
        sampleRate = inputFormat.sampleRate
        startTask()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        if rotating {
            held.append(buffer)
            lock.unlock()
            return
        }
        let request = self.request
        appendedFrames += AVAudioFramePosition(buffer.frameLength)
        let rotate = request?.requiresOnDeviceRecognition == false && sampleRate > 0 && Double(appendedFrames) >= ChatDictationSFRecognizer.requestLimit * sampleRate
        rotating = rotate
        request?.append(buffer)
        lock.unlock()
        if rotate { request?.endAudio() }
    }

    private func startTask() {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        if #available(macOS 13.0, *) { request.addsPunctuation = ChatDictationPunctuation.automatic }
        lock.lock()
        self.request = request
        let held = self.held
        self.held = []
        rotating = false
        appendedFrames = 0
        for buffer in held {
            appendedFrames += AVAudioFramePosition(buffer.frameLength)
            request.append(buffer)
        }
        lock.unlock()
        let identifier = ObjectIdentifier(request)
        task = recognizer.recognitionTask(with: request, resultHandler: { [weak self] result, error in
            DispatchQueue.main.async { self?.handle(result: result, error: error, request: identifier) }
        })
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?, request identifier: ObjectIdentifier) {
        guard !ended, let current = request, ObjectIdentifier(current) == identifier else { return }
        if let result {
            partial = result.bestTranscription.formattedString
            let confidences = result.bestTranscription.segments.map { Double($0.confidence) }.filter { $0 > 0 }
            let confidence = confidences.isEmpty ? nil : confidences.reduce(0, +) / Double(confidences.count)
            session?.update(self, text: transcript, confidence: confidence)
            if result.isFinal {
                let carrying = lock.withLock { rotating }
                if stopping && !carrying {
                    end(failed: false)
                } else {
                    commitPartial()
                    startTask()
                    if stopping { request?.endAudio() }
                }
                return
            }
        }
        if let error = error as NSError? {
            if !stopping, error.code == 1110, ProcessInfo.processInfo.systemUptime - lastRestart > 1 {
                lastRestart = ProcessInfo.processInfo.systemUptime
                commitPartial()
                startTask()
            } else {
                end(failed: !stopping && transcript.isEmpty && ![203, 216, 301, 1110].contains(error.code))
            }
        }
    }

    func finishInput() { if !lock.withLock({ rotating }) { request?.endAudio() } }

    func releaseInput(cancelled: Bool) {
        task?.cancel()
        task = nil
        lock.lock()
        request = nil
        held = []
        lock.unlock()
    }

    func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {
        if !available { end(failed: transcript.isEmpty) }
    }
}

@available(macOS 26.0, *)
private final class ChatDictationAnalyzerRecognizer: ChatDictationCandidate, ChatDictationRecognizer, @unchecked Sendable {
    private let transcriber: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let stream: AsyncStream<AnalyzerInput>
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let converterLock = NSLock()
    private var converter: AVAudioConverter?
    private var resultsTask: Task<Void, Never>?
    private static let assetsLock = NSLock()
    private static var installing = Set<String>()

    static func make(identifier: String) async -> ChatDictationAnalyzerRecognizer? {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)) else { return nil }
        let transcriber = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: ChatDictationPunctuation.automatic ? [.punctuation] : [], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence])
        let status = await AssetInventory.status(forModules: [transcriber])
        guard status == .installed else {
            if status == .supported, assetsLock.withLock({ installing.insert(locale.identifier).inserted }) {
                Task.detached {
                    try? await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
                    _ = assetsLock.withLock { installing.remove(locale.identifier) }
                }
            }
            return nil
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return nil }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        do {
            try await analyzer.prepareToAnalyze(in: format)
        } catch {
            await analyzer.cancelAndFinishNow()
            return nil
        }
        return ChatDictationAnalyzerRecognizer(transcriber: transcriber, analyzer: analyzer, format: format)
    }

    private init(transcriber: DictationTranscriber, analyzer: SpeechAnalyzer, format: AVAudioFormat) {
        self.transcriber = transcriber
        self.format = format
        self.analyzer = analyzer
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        self.stream = stream
        self.input = input
    }

    func start(inputFormat: AVAudioFormat) {
        converterLock.lock()
        converter = AVAudioConverter(from: inputFormat, to: format)
        converterLock.unlock()

        let transcriber = self.transcriber
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    let isFinal = result.isFinal
                    let confidence = ChatDictationAnalyzerRecognizer.meanConfidence(of: result.text)
                    DispatchQueue.main.async { self?.handle(text: text, isFinal: isFinal, confidence: confidence) }
                }
                DispatchQueue.main.async { self?.end(failed: false) }
            } catch {
                DispatchQueue.main.async { self?.end(failed: true) }
            }
        }

        let analyzer = self.analyzer
        let stream = self.stream
        Task { [weak self] in
            do {
                try await analyzer.start(inputSequence: stream)
            } catch {
                DispatchQueue.main.async { self?.end(failed: true) }
            }
        }
    }

    private static func meanConfidence(of text: AttributedString) -> Double? {
        let values = text.runs.compactMap { $0[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        converterLock.lock()
        let converter = self.converter
        let converted = ChatDictationAnalyzerRecognizer.convert(buffer, with: converter, to: format)
        converterLock.unlock()
        if let converted { input.yield(AnalyzerInput(buffer: converted)) }
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter?, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer.format == format ? buffer : nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error, withInputFrom: { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        })
        guard status != .error, error == nil, output.frameLength > 0 else { return nil }
        return output
    }

    private func handle(text: String, isFinal: Bool, confidence: Double?) {
        guard !ended else { return }
        partial = text
        if isFinal { commitPartial() }
        session?.update(self, text: transcript, confidence: confidence)
    }

    func finishInput() {
        input.finish()
        let analyzer = self.analyzer
        Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
    }

    func releaseInput(cancelled: Bool) {
        input.finish()
        resultsTask?.cancel()
        resultsTask = nil
        if cancelled || !stopping {
            let analyzer = self.analyzer
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}
