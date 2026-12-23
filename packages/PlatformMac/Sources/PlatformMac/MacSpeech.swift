import AVFoundation
import PlatformMacSystem
import PlatformServices
import Speech

public extension MacPlatform {
    var speech: PlatformSpeech { MacSpeech.shared }
}

final class MacSpeech: PlatformSpeech {
    static let shared = MacSpeech()

    var isSupported: Bool {
        if #available(macOS 10.15, *) { return true }
        return false
    }

    var supportedLocales: [String] {
        guard #available(macOS 10.15, *) else { return [] }
        return SFSpeechRecognizer.supportedLocales().map(\.identifier)
    }

    func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        guard #available(macOS 10.15, *) else { return completion(false) }
        let status = SFSpeechRecognizer.authorizationStatus()
        guard status == .notDetermined else { return completion(status == .authorized) }
        SFSpeechRecognizer.requestAuthorization { completion($0 == .authorized) }
    }

    func isAvailable(locale: String, requiresOnDevice: Bool) -> Bool {
        guard #available(macOS 10.15, *) else { return false }
        return MacSpeech.recognizer(locale: locale, requiresOnDevice: requiresOnDevice) != nil
    }

    func makeRecognizer(locale: String, requiresOnDevice: Bool, punctuates: @escaping () -> Bool, completion: @escaping (PlatformSpeechRecognizer?) -> Void) {
        guard #available(macOS 10.15, *) else { return completion(nil) }
        let system: () -> PlatformSpeechRecognizer? = {
            MacSpeech.recognizer(locale: locale, requiresOnDevice: requiresOnDevice).map { MacSpeechRecognizer($0, punctuates: punctuates) }
        }
        guard #available(macOS 26.0, *) else { return completion(system()) }
        Task { @MainActor in
            let analyzer = await MacSpeechAnalyzer.make(locale: locale, punctuates: punctuates())
            completion(analyzer ?? system())
        }
    }

    @available(macOS 10.15, *)
    private static func recognizer(locale: String, requiresOnDevice: Bool) -> SFSpeechRecognizer? {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable,
              !requiresOnDevice || recognizer.supportsOnDeviceRecognition else { return nil }
        return recognizer
    }

    static func end(code: Int) -> PlatformSpeechEnd {
        switch code {
        case 1110: return .silence
        case 203, 216, 301: return .stopped
        default: return .failed
        }
    }
}

extension AVAudioFormat {
    static func mono(sampleRate: Double) -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    }

    func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        let count = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: self, frameCapacity: count), let channel = buffer.floatChannelData?[0] else { return nil }
        for (index, sample) in samples.enumerated() { channel[index] = sample }
        buffer.frameLength = count
        return buffer
    }
}

@available(macOS 10.15, *)
private final class MacSpeechRecognizer: PlatformSpeechRecognizer {
    private let recognizer: SFSpeechRecognizer
    private let punctuates: () -> Bool

    init(_ recognizer: SFSpeechRecognizer, punctuates: @escaping () -> Bool) {
        (self.recognizer, self.punctuates) = (recognizer, punctuates)
        recognizer.queue = .main
    }

    func makeTask(sampleRate: Double) -> PlatformSpeechTask {
        MacSpeechTask(recognizer, punctuates: punctuates(), format: .mono(sampleRate: sampleRate))
    }
}

@available(macOS 10.15, *)
private final class MacSpeechTask: NSObject, PlatformSpeechTask, SFSpeechRecognizerDelegate {
    private let recognizer: SFSpeechRecognizer
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let format: AVAudioFormat
    private var task: SFSpeechRecognitionTask?
    private var handler: ((PlatformSpeechEvent) -> Void)?
    var audioLimit: TimeInterval? { request.requiresOnDeviceRecognition ? nil : 50 }

    init(_ recognizer: SFSpeechRecognizer, punctuates: Bool, format: AVAudioFormat) {
        (self.recognizer, self.format) = (recognizer, format)
        super.init()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        if #available(macOS 13.0, *) { request.addsPunctuation = punctuates }
    }

    func start(_ handler: @escaping (PlatformSpeechEvent) -> Void) {
        self.handler = handler
        recognizer.delegate = self
        task = recognizer.recognitionTask(with: request, resultHandler: { result, error in
            DispatchQueue.main.async { MacSpeechTask.report(result, error, to: handler) }
        })
    }

    private static func report(_ result: SFSpeechRecognitionResult?, _ error: Error?, to handler: (PlatformSpeechEvent) -> Void) {
        if let result {
            let confidences = result.bestTranscription.segments.map { Double($0.confidence) }.filter { $0 > 0 }
            let confidence = confidences.isEmpty ? nil : confidences.reduce(0, +) / Double(confidences.count)
            handler(.transcript(result.bestTranscription.formattedString, confidence: confidence, isFinal: result.isFinal))
            if result.isFinal { return handler(.ended(.completed)) }
        }
        if let error = error as NSError? { handler(.ended(MacSpeech.end(code: error.code))) }
    }

    func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {
        if !available { handler?(.ended(.failed)) }
    }

    func append(_ samples: [Float]) { if let buffer = format.buffer(samples) { request.append(buffer) } }
    func endAudio() { request.endAudio() }
    func cancel() { task?.cancel() }
}

@available(macOS 26.0, *)
private final class MacSpeechAnalyzer: PlatformSpeechRecognizer, PlatformSpeechTask, @unchecked Sendable {
    let audioLimit: TimeInterval? = nil
    private let transcriber: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let stream: AsyncStream<AnalyzerInput>
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private var source: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var results: Task<Void, Never>?
    private var handler: ((PlatformSpeechEvent) -> Void)?
    private var audioEnded = false, finished = false
    private static let assetsLock = NSLock()
    private static var installing = Set<String>()

    static func make(locale identifier: String, punctuates: Bool) async -> PlatformSpeechRecognizer? {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)) else { return nil }
        let transcriber = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: punctuates ? [.punctuation] : [], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence])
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
        return MacSpeechAnalyzer(transcriber: transcriber, analyzer: analyzer, format: format)
    }

    private init(transcriber: DictationTranscriber, analyzer: SpeechAnalyzer, format: AVAudioFormat) {
        (self.transcriber, self.analyzer, self.format) = (transcriber, analyzer, format)
        (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
    }

    func makeTask(sampleRate: Double) -> PlatformSpeechTask {
        let source = AVAudioFormat.mono(sampleRate: sampleRate)
        self.source = source
        converter = AVAudioConverter(from: source, to: format)
        return self
    }

    func start(_ handler: @escaping (PlatformSpeechEvent) -> Void) {
        self.handler = handler
        let transcriber = self.transcriber, analyzer = self.analyzer, stream = self.stream
        results = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    let isFinal = result.isFinal
                    let confidence = MacSpeechAnalyzer.meanConfidence(of: result.text)
                    DispatchQueue.main.async { [weak self] in self?.report(.transcript(text, confidence: confidence, isFinal: isFinal)) }
                }
                DispatchQueue.main.async { [weak self] in self?.report(.ended(.stopped)) }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.report(.ended(.failed)) }
            }
        }
        Task { [weak self] in
            do {
                try await analyzer.start(inputSequence: stream)
            } catch {
                DispatchQueue.main.async { [weak self] in self?.report(.ended(.failed)) }
            }
        }
    }

    private func report(_ event: PlatformSpeechEvent) {
        if case .ended = event { finished = true }
        handler?(event)
    }

    private static func meanConfidence(of text: AttributedString) -> Double? {
        let values = text.runs.compactMap { $0[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    func append(_ samples: [Float]) {
        if let buffer = source?.buffer(samples), let converted = convert(buffer) { input.yield(AnalyzerInput(buffer: converted)) }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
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

    func endAudio() {
        audioEnded = true
        input.finish()
        let analyzer = self.analyzer
        Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
    }

    func cancel() {
        input.finish()
        results?.cancel()
        results = nil
        if !audioEnded || !finished {
            let analyzer = self.analyzer
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}

final class MacAACEncoder: PlatformAACEncoder {
    static func extractPCM(from sampleBuffer: AnyObject) -> PlatformAudioPCMChunk? {
        guard let chunk = MacAACEncoderBridge.extractPCM(from: sampleBuffer) else { return nil }
        return PlatformAudioPCMChunk(
            sampleRate: chunk.sampleRate,
            channels: chunk.channels,
            frameCount: chunk.frameCount,
            interleavedFloat32PCM: chunk.interleavedFloat32PCM
        )
    }

    private let bridge: MacAACEncoderBridge
    var primingFrames: Int64 { bridge.primingFrames }

    init?(configuration: PlatformAACEncoderConfiguration) {
        guard let bridge = MacAACEncoderBridge(
            inputSampleRate: configuration.inputSampleRate,
            inputChannels: configuration.inputChannels,
            outputSampleRate: configuration.outputSampleRate,
            outputChannels: configuration.outputChannels,
            bitRate: configuration.bitRate
        ) else {
            return nil
        }
        self.bridge = bridge
    }

    func encode(interleavedFloat32PCM data: Data) -> [Data]? {
        bridge.encodeInterleavedFloat(data)
    }

    func finish() -> [Data]? {
        bridge.finish()
    }
}
