import Foundation
import PlatformServices
import TelegramRust

public enum ChatDictationError: String, Error { case microphoneDenied, speechDenied, unsupportedLanguage, unavailable, failed }

public protocol ChatDictationEngine: AnyObject {
    var onTranscript: ((String) -> Void)? { get set }
    var onLevel: ((CGFloat) -> Void)? { get set }
    var onFinish: ((ChatDictationError?) -> Void)? { get set }
    func start()
    func stop()
    func cancel()
}

package protocol ChatDictationSource: AnyObject {
    var sampleRate: Double { get }
    var onLevel: ((CGFloat) -> Void)? { get set }
    var onEnded: (() -> Void)? { get set }
    func start(_ consume: @escaping ([Float]) -> Void)
    func finish(_ completion: @escaping () -> Void)
    func stop()
}

package enum ChatDictationPunctuation {
    private static let key = "kChatDictationAutomaticPunctuation"

    package static var automatic: Bool {
        get { UserDefaults.settings.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.settings.set(newValue, forKey: key) }
    }
}

private final class ChatDictationCandidate {
    weak var session: ChatDictationSession?
    var text = ""
    private(set) var score = 0.0
    private var standing = [0, 0, Double.nan]
    private(set) var ended = false
    private let recognizer: PlatformSpeechRecognizer
    private let priority: Int
    private let sampleRate: Double
    private var committed = "", partial = ""
    private var stopping = false
    private var lastRestart: TimeInterval = 0
    private var taskID = 0
    private let lock = NSLock()
    private var task: PlatformSpeechTask?
    private var appendedFrames = 0
    private var rotating = false
    private var held: [[Float]] = []

    private var transcript: String { ChatInputDictationText.join(committed, partial) }

    init(recognizer: PlatformSpeechRecognizer, priority: Int, sampleRate: Double) {
        self.recognizer = recognizer
        self.priority = priority
        self.sampleRate = sampleRate
        hear("", confidence: nil)
    }

    func hear(_ current: String, confidence: Double?) {
        var input: [UInt8] = []
        for number in standing + [confidence ?? .nan] { input.append(littleEndian: number.bitPattern) }
        input.append(priority == 0 ? 1 : 0)
        for text in [text, current] { input.append(counted: text.utf8) }
        var answer = TelegramRustReader(telegram_speech_routing_codes(18, input, input.count).bytes ?? [])
        standing = standing.map { _ in answer.f64() ?? .nan }
        score = answer.f64() ?? 0
        text = current
    }

    func startTask() {
        taskID += 1
        let id = taskID, next = recognizer.makeTask(sampleRate: sampleRate)
        lock.withLock {
            task = next
            appendedFrames = held.reduce(0) { $0 + $1.count }
            held.forEach(next.append)
            held = []
            rotating = false
        }
        next.start { [weak self] event in self?.handle(event, from: id) }
    }

    func append(_ samples: [Float]) {
        let full: PlatformSpeechTask? = lock.withLock {
            guard !rotating else {
                held.append(samples)
                return nil
            }
            appendedFrames += samples.count
            task?.append(samples)
            guard let limit = task?.audioLimit, Double(appendedFrames) >= limit * sampleRate else { return nil }
            rotating = true
            return task
        }
        full?.endAudio()
    }

    private func handle(_ event: PlatformSpeechEvent, from id: Int) {
        guard !ended, id == taskID else { return }
        switch event {
        case let .transcript(text, confidence, isFinal):
            partial = text
            session?.update(self, text: transcript, confidence: confidence)
            if isFinal { commitPartial() }
        case let .ended(reason):
            let carrying = lock.withLock { rotating }, now = ProcessInfo.processInfo.systemUptime
            switch reason {
            case .completed where !stopping || carrying:
                startTask()
                if stopping { task?.endAudio() }
            case .silence where !stopping && now - lastRestart > 1:
                lastRestart = now
                commitPartial()
                startTask()
            default: end(failed: reason == .failed && !stopping)
            }
        }
    }

    private func commitPartial() {
        committed = transcript
        partial = ""
    }

    func finishAudio() {
        guard !ended, !stopping else { return }
        stopping = true
        if !lock.withLock({ rotating }) { task?.endAudio() }
    }

    func cancel() { end(failed: false, cancelled: true) }

    private func end(failed: Bool, cancelled: Bool = false) {
        guard !ended else { return }
        ended = true
        task?.cancel()
        lock.withLock {
            task = nil
            held = []
        }
        if !cancelled { session?.ended(self, failed: failed && transcript.isEmpty) }
        session = nil
    }
}

private final class ChatDictationSession: ChatDictationEngine {
    var onTranscript: ((String) -> Void)?
    var onLevel: ((CGFloat) -> Void)? { didSet { source.onLevel = onLevel } }
    var onFinish: ((ChatDictationError?) -> Void)?

    private static let decisionDelay: TimeInterval = 1.5
    private static let forcedDecisionDelay: TimeInterval = 3.0
    private static let decisionMargin: Double = 0.12

    private let source: ChatDictationSource
    private let lock = NSLock()
    private var feeding: [ChatDictationCandidate] = []
    private var fedFrames = 0
    private var audioFinished = false
    private var candidates: [ChatDictationCandidate]
    private var best: ChatDictationCandidate? { candidates.filter { !$0.text.isEmpty }.max { $0.score < $1.score } }
    private var leader: ChatDictationCandidate
    private var winner: ChatDictationCandidate?
    private var speechStart: TimeInterval?
    private var stopping = false, finished = false
    private var timeout: DispatchWorkItem?

    init(recognizers: [PlatformSpeechRecognizer], source: ChatDictationSource) {
        precondition(!recognizers.isEmpty)
        self.source = source
        self.candidates = recognizers.enumerated().map { ChatDictationCandidate(recognizer: $0.element, priority: $0.offset, sampleRate: source.sampleRate) }
        self.leader = candidates[0]
        if candidates.count == 1 { self.winner = candidates[0] }
    }

    func start() {
        for candidate in candidates { candidate.session = self }
        lock.withLock { feeding = candidates }
        for candidate in candidates { candidate.startTask() }
        source.onEnded = { [weak self] in self?.stop() }
        source.start { [weak self] samples in self?.feed(samples) }
    }

    private func feed(_ samples: [Float]) {
        lock.lock()
        let feeding = self.feeding
        fedFrames += samples.count
        lock.unlock()
        for candidate in feeding { candidate.append(samples) }
    }

    func update(_ candidate: ChatDictationCandidate, text: String, confidence: Double?) {
        guard !finished else { return }
        if let winner {
            if winner === candidate {
                candidate.text = text
                onTranscript?(text)
            }
            return
        }
        candidate.hear(text, confidence: confidence)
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

    private func decide(_ chosen: ChatDictationCandidate) {
        guard winner == nil else { return }
        winner = chosen
        leader = chosen
        let losers = candidates.filter { $0 !== chosen }
        candidates = [chosen]
        lock.withLock { feeding = [chosen] }
        for loser in losers { loser.cancel() }
        onTranscript?(chosen.text)
    }

    func ended(_ candidate: ChatDictationCandidate, failed: Bool) {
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
        if best === candidate { return finish(nil) }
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
        let seconds = lock.withLock { Double(fedFrames) / source.sampleRate }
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

package enum ChatDictationEngineFactory {
    private static func ask(_ operation: UInt64, _ lists: [String]..., texts: [String] = []) -> TelegramRustReader {
        var input: [UInt8] = []
        let system = SystemLanguage.preferredLanguages + [SystemLanguage.formats.identifier]
        for list in [Platform.current.speech.supportedLocales, system] + lists { input.append(strings: list) }
        for text in texts { input.append(counted: text.utf8) }
        return TelegramRustReader(telegram_speech_routing_codes(operation, input, input.count).bytes ?? [])
    }

    package static func locales(selection: String?, chatLanguage: String?, suggestedLanguages: [String]) -> (selected: String?, automatic: [String]) {
        var answer = ask(12, suggestedLanguages, texts: [chatLanguage ?? "", selection ?? ""])
        return (answer.strings().first, answer.strings())
    }

    package static func menu() -> [(language: Int, locale: String, flag: String)] {
        var answer = ask(13), menu: [(Int, String, String)] = []
        while let language = answer.count(), let locale = answer.string(), let flag = answer.string() { menu.append((language, locale, flag)) }
        return menu
    }

    package static func make(selection: String?, chatLanguage: String?, suggestedLanguages: [String] = [], requiresOnDevice: Bool, source: ChatDictationSource, completion: @escaping (Result<ChatDictationEngine, ChatDictationError>) -> Void) {
        let locales = locales(selection: selection, chatLanguage: chatLanguage, suggestedLanguages: suggestedLanguages)
        let identifiers = selection == nil ? locales.automatic.prefix(4) : locales.selected.map { [$0] } ?? []
        guard !identifiers.isEmpty else { return completion(.failure(.unsupportedLanguage)) }
        makeRecognizers(identifiers, requiresOnDevice: requiresOnDevice) { recognizers in
            completion(recognizers.isEmpty ? .failure(.unavailable) : .success(ChatDictationSession(recognizers: recognizers, source: source)))
        }
    }

    private static func makeRecognizers(_ identifiers: ArraySlice<String>, requiresOnDevice: Bool, made: [PlatformSpeechRecognizer] = [], completion: @escaping ([PlatformSpeechRecognizer]) -> Void) {
        guard made.count < 2, let identifier = identifiers.first else { return completion(made) }
        Platform.current.speech.makeRecognizer(locale: identifier, requiresOnDevice: requiresOnDevice || !made.isEmpty, punctuates: { ChatDictationPunctuation.automatic }) { recognizer in
            makeRecognizers(identifiers.dropFirst(), requiresOnDevice: requiresOnDevice, made: recognizer.map { made + [$0] } ?? made, completion: completion)
        }
    }

    package static func automaticIdentifiers(candidates: [String], requiresOnDevice: Bool) -> [String] {
        var chosen: [String] = []
        for identifier in candidates {
            if Platform.current.speech.isAvailable(locale: identifier, requiresOnDevice: requiresOnDevice || !chosen.isEmpty) {
                chosen.append(identifier)
                if chosen.count == 2 { break }
            }
        }
        return chosen
    }
}
