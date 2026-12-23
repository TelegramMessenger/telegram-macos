import Foundation
import PlatformServices

public enum WindowsSpeechEventKind: UInt16, Sendable {
    case endOfStream = 34, recognition = 38, hypothesis = 39, falseRecognition = 43
}

public struct WindowsSpeechEvent: Equatable, Sendable {
    public let kind: UInt16
    public let text: String
    public let status: Int32

    public init(kind: UInt16, text: String = "", status: Int32 = 0) {
        self.kind = kind
        self.text = text
        self.status = status
    }
}

public struct WindowsSpeechEngine: Equatable, Sendable {
    public let token: String
    public let attributes: [String: String]

    public init(token: String, attributes: [String: String]) {
        self.token = token
        self.attributes = attributes
    }

    var dictationLanguages: [UInt32] {
        guard attribute("Dictation") != nil else { return [] }
        let languages = (attribute("Language") ?? "").split(separator: ";")
            .compactMap { UInt32($0.trimmingCharacters(in: .whitespaces), radix: 16) }.filter { $0 != 0 }
        let regional = languages.filter { ($0 >> 10) & 0x3F != 0 }
        return regional.isEmpty ? languages : regional
    }

    private func attribute(_ name: String) -> String? {
        attributes.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

public protocol WindowsSpeechStream: AnyObject {
    func write(_ samples: [Int16])
    func finish()
    func close()
}

public protocol WindowsSpeechHost: AnyObject {
    func engines() -> [WindowsSpeechEngine]
    func localeName(_ language: UInt32) -> String?
    func open(_ engine: WindowsSpeechEngine, sampleRate: UInt32, receive: @escaping (WindowsSpeechEvent) -> Void) -> WindowsSpeechStream?
}

public final class WindowsSpeech: PlatformSpeech {
    private let host: WindowsSpeechHost
    private let onMain: (@escaping () -> Void) -> Void

    public init(host: WindowsSpeechHost, onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.host = host
        self.onMain = onMain
    }

    public var isSupported: Bool { !installed.isEmpty }
    public var supportedLocales: [String] { installed.map { $0.locale } }

    public func requestAuthorization(_ completion: @escaping (Bool) -> Void) { completion(isSupported) }

    public func isAvailable(locale: String, requiresOnDevice: Bool) -> Bool { engine(for: locale) != nil }

    public func makeRecognizer(locale: String, requiresOnDevice: Bool, punctuates: @escaping () -> Bool, completion: @escaping (PlatformSpeechRecognizer?) -> Void) {
        completion(engine(for: locale).map { WindowsSpeechRecognizer(host: host, engine: $0, onMain: onMain) })
    }

    private var installed: [(locale: String, engine: WindowsSpeechEngine)] {
        var known = Set<String>()
        var found: [(locale: String, engine: WindowsSpeechEngine)] = []
        for engine in host.engines() {
            for language in engine.dictationLanguages {
                if let locale = host.localeName(language), !locale.isEmpty, known.insert(Self.key(locale)).inserted { found.append((locale, engine)) }
            }
        }
        return found
    }

    private func engine(for locale: String) -> WindowsSpeechEngine? {
        installed.first { Self.key($0.locale) == Self.key(locale) }?.engine
    }

    private static func key(_ locale: String) -> String { locale.replacingOccurrences(of: "_", with: "-").lowercased() }
}

private final class WindowsSpeechRecognizer: PlatformSpeechRecognizer {
    private let host: WindowsSpeechHost
    private let engine: WindowsSpeechEngine
    private let onMain: (@escaping () -> Void) -> Void

    init(host: WindowsSpeechHost, engine: WindowsSpeechEngine, onMain: @escaping (@escaping () -> Void) -> Void) {
        self.host = host
        self.engine = engine
        self.onMain = onMain
    }

    func makeTask(sampleRate: Double) -> PlatformSpeechTask {
        WindowsSpeechTask(host: host, engine: engine, sampleRate: sampleRate, onMain: onMain)
    }
}

private final class WindowsSpeechTask: PlatformSpeechTask {
    let audioLimit: TimeInterval? = nil
    private let host: WindowsSpeechHost
    private let engine: WindowsSpeechEngine
    private let sampleRate: UInt32?
    private let onMain: (@escaping () -> Void) -> Void
    private let lock = NSRecursiveLock()
    private var handler: ((PlatformSpeechEvent) -> Void)?
    private var stream: WindowsSpeechStream?
    private var waiting: [Int16] = []
    private var hasStarted = false
    private var audioEnded = false
    private var isOver = false
    private var showsHypothesis = false

    init(host: WindowsSpeechHost, engine: WindowsSpeechEngine, sampleRate: Double, onMain: @escaping (@escaping () -> Void) -> Void) {
        self.host = host
        self.engine = engine
        self.sampleRate = (8_000 ... 192_000).contains(sampleRate) ? UInt32(sampleRate.rounded()) : nil
        self.onMain = onMain
    }

    deinit { stream?.close() }

    func start(_ handler: @escaping (PlatformSpeechEvent) -> Void) {
        let isFirst: Bool = lock.withLock {
            guard !hasStarted, !isOver else { return false }
            hasStarted = true
            self.handler = handler
            return true
        }
        guard isFirst else { return }
        let opened = sampleRate.flatMap { rate in
            host.open(engine, sampleRate: rate) { [weak self] event in
                self?.onMain { [weak self] in self?.receive(event) }
            }
        }
        guard let stream = opened else { return onMain { [weak self] in self?.end(.failed) } }
        let isKept: Bool = lock.withLock {
            guard !isOver else { return false }
            if !waiting.isEmpty { stream.write(waiting) }
            waiting = []
            if audioEnded { stream.finish() }
            self.stream = stream
            return true
        }
        if !isKept { stream.close() }
    }

    func append(_ samples: [Float]) {
        let pcm = samples.map { $0.isNaN ? 0 : Int16((min(1, max(-1, $0)) * 32_767).rounded()) }
        lock.withLock {
            guard !audioEnded, !isOver, !pcm.isEmpty else { return }
            if let stream = stream { stream.write(pcm) } else { waiting += pcm }
        }
    }

    func endAudio() {
        lock.withLock {
            guard !audioEnded, !isOver else { return }
            audioEnded = true
            stream?.finish()
        }
    }

    func cancel() { _ = close() }

    private func receive(_ event: WindowsSpeechEvent) {
        switch WindowsSpeechEventKind(rawValue: event.kind) {
        case .hypothesis:
            showsHypothesis = true
            send(event.text, isFinal: false)
        case .recognition:
            showsHypothesis = false
            send(event.text, isFinal: true)
        case .falseRecognition:
            if showsHypothesis { send("", isFinal: false) }
            showsHypothesis = false
        case .endOfStream:
            end(event.status >= 0 && lock.withLock { audioEnded } ? .stopped : .failed)
        case nil:
            break
        }
    }

    private func send(_ text: String, isFinal: Bool) {
        lock.withLock { handler }?(.transcript(text, confidence: nil, isFinal: isFinal))
    }

    private func end(_ reason: PlatformSpeechEnd) { close()?(.ended(reason)) }

    private func close() -> ((PlatformSpeechEvent) -> Void)? {
        let last: (stream: WindowsSpeechStream?, handler: ((PlatformSpeechEvent) -> Void)?) = lock.withLock {
            defer { (stream, handler, waiting, isOver) = (nil, nil, [], true) }
            return (stream, handler)
        }
        last.stream?.close()
        return last.handler
    }
}
