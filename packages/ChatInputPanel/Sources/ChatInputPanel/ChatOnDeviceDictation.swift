import Foundation
import OnDeviceSpeech
import SwiftSignalKit
import TelegramCore
import TelegramRust

@available(macOS 10.15, *)
final class ChatOnDeviceDictation: ChatDictationEngine, @unchecked Sendable {
    var onTranscript: ((String) -> Void)?
    var onLevel: ((CGFloat) -> Void)? { didSet { source.onLevel = onLevel } }
    var onFinish: ((ChatDictationError?) -> Void)?

    private let source: ChatDictationRecordingSource
    private let account: Account
    private let peerId: EnginePeer.Id
    private let models = SpeechModels.shared
    private let queue = DispatchQueue(label: "org.telegram.dictation", qos: .userInitiated)
    private let cancelled = Atomic(value: false)
    private let autoDetect: Bool
    private var stopping = false

    private var poll: DispatchSourceTimer?
    private var starting: Task<Void, Never>?
    private var initialRoute: SpeechRoute?
    private var loadTask: Task<Void, Never>?
    private var loadedRoute, requestedRoute: SpeechRoute?
    private var loadID: UUID?
    private var languageTask: Task<Void, Never>?
    private var session: SpeechSession?
    private var pcm: [Float] = []
    private var cursor = 0
    private var currentLanguage: String?
    private var committed: [SpeechWord] = []
    private var partial: [SpeechWord] = []
    private let schedule = telegram_speech_routing_open(3, [], 0).object ?? 0
    private var confirmedLanguage: String?
    private var captureEnded = false, repumpScheduled = false
    private var flushing = false, finished = false

    init(source: ChatDictationRecordingSource, account: Account, peerId: EnginePeer.Id) {
        self.source = source
        self.account = account
        self.peerId = peerId
        self.autoDetect = models.autoDetect
    }

    func start() {
        source.onEnded = { [weak self] in self?.stop() }
        source.start { [weak self] samples in
            self?.queue.async { [weak self] in
                guard let self, !self.finished, !self.cancelled.with({ $0 }) else { return }
                self.pcm.append(contentsOf: samples)
                if self.autoDetect { self.tellSchedule(0, hearing: samples) }
            }
        }
        queue.async { [weak self] in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            let poll = DispatchSource.makeTimerSource(queue: self.queue)
            poll.schedule(deadline: .now(), repeating: .milliseconds(40), leeway: .milliseconds(5))
            poll.setEventHandler { [weak self] in self?.pump() }
            self.poll = poll
            poll.resume()
            self.findStartingRoute()
        }
    }

    func stop() {
        guard !stopping else { return }
        stopping = true
        source.finish { [weak self] in
            self?.queue.async { [weak self] in
                guard let self, !self.finished else { return }
                self.captureEnded = true
                self.languageTask?.cancel()
                self.languageTask = nil
                self.pump()
            }
        }
    }

    func cancel() {
        _ = cancelled.swap(true)
        source.stop()
        onLevel = nil
        onTranscript = nil
        onFinish = nil
        queue.async { [weak self] in self?.teardown() }
    }

    deinit {
        teardown()
        _ = loom_bridge_free(schedule)
    }

    @discardableResult
    private func tellSchedule(_ event: UInt8, _ counts: Int..., hearing samples: [Float] = []) -> Int? {
        var input: [UInt8] = []
        input.append(littleEndian: schedule)
        input.append(event)
        for count in counts { input.append(littleEndian: UInt64(count)) }
        input += Data(bytes: samples, count: samples.count * 4)
        var answer = TelegramRustReader(telegram_speech_routing_codes(19, input, input.count).bytes ?? [])
        return answer.u64().map(Int.init)
    }

    private func findStartingRoute() {
        starting = Task.detached(priority: .userInitiated) { [weak self, models, account, peerId] in
            let route = await models.startingRoute(account: account, peerId: peerId, preferRemembered: true)
            guard !Task.isCancelled else { return }
            self?.queue.async { [weak self] in
                guard let self, !self.finished, !self.cancelled.with({ $0 }) else { return }
                self.starting = nil
                guard let route else { return self.complete(.unsupportedLanguage) }
                self.initialRoute = route
                self.request(route)
            }
        }
    }

    private func request(_ route: SpeechRoute) {
        guard route != requestedRoute else { return }
        loadTask?.cancel()
        loadTask = nil
        requestedRoute = nil
        loadID = nil
        guard route != loadedRoute else { return }
        let id = UUID()
        loadID = id
        requestedRoute = route
        loadTask = Task.detached(priority: .userInitiated) { [weak self, models] in
            let recognizer = await models.load(route, explicit: true)
            guard !Task.isCancelled else { return }
            self?.queue.async { [weak self] in
                guard let self, self.loadID == id, !self.finished, !self.cancelled.with({ $0 }) else { return }
                self.loadID = nil
                self.loadTask = nil
                self.requestedRoute = nil
                guard let session = recognizer?.session(route: route) else {
                    guard self.session == nil else { return }
                    if let initial = self.initialRoute, route != initial { return self.request(initial) }
                    return self.complete(.unavailable)
                }
                let replacesSession = self.session != nil
                self.session = session
                self.loadedRoute = route
                self.cursor = 0
                self.committed.removeAll(keepingCapacity: true)
                self.partial.removeAll(keepingCapacity: true)
                if replacesSession { self.publish("") }
                self.currentLanguage = route.languages.first
                self.pump()
            }
        }
    }

    private func pump() {
        guard !finished, !flushing, !cancelled.with({ $0 }) else { return }
        if !captureEnded { inspectLanguage() }
        guard let session, let route = loadedRoute else { return }
        if cursor < pcm.count {
            let end = min(cursor + 5_120, pcm.count)
            let events = session.push(pcm[cursor ..< end])
            cursor = end
            update(events)
            if cursor < pcm.count {
                guard !repumpScheduled else { return }
                repumpScheduled = true
                return queue.async { [weak self] in
                    self?.repumpScheduled = false
                    self?.pump()
                }
            }
        }
        guard captureEnded, loadTask == nil else { return }
        flushing = true
        poll?.cancel()
        poll = nil
        update(session.finish())
        self.session = nil
        guard autoDetect, confirmedLanguage == nil, !pcm.isEmpty else { return complete(nil) }
        finishLanguage(route)
    }

    private func inspectLanguage() {
        guard autoDetect, languageTask == nil, let route = loadedRoute ?? requestedRoute,
              let minimum = tellSchedule(1, pcm.count) else { return }
        let snapshot = pcm
        languageTask = Task.detached(priority: .userInitiated) { [weak self, models] in
            let speech = SpeechLanguageVerdict.speechOnly(snapshot)
            guard !Task.isCancelled else { return }
            let verdict = speech.count >= minimum ? await models.languageID(speech, wait: true, explicit: true, alreadySpeech: true) : nil
            guard !Task.isCancelled else { return }
            self?.queue.async { [weak self] in
                guard let self, !self.captureEnded, !self.finished, !self.cancelled.with({ $0 }) else { return }
                self.languageTask = nil
                self.tellSchedule(2, speech.count, snapshot.count)
                let current = self.loadedRoute ?? self.requestedRoute ?? route
                if let language = verdict?.language(previous: self.confirmedLanguage),
                   let selected = self.models.route(for: language, current: current) {
                    self.confirmedLanguage = language
                    self.models.rememberDictationLanguage(language)
                    self.request(selected)
                }
            }
        }
    }

    private func finishLanguage(_ route: SpeechRoute) {
        let snapshot = pcm
        languageTask = Task.detached(priority: .userInitiated) { [weak self, models, currentLanguage] in
            let verdict = await models.languageID(snapshot, wait: true, explicit: true)
            guard !Task.isCancelled else { return }
            let sure = verdict?.language(minimum: 0.6)
            var selected: SpeechRoute?
            if let sure {
                selected = models.route(for: sure, current: route)
            } else if let verdict {
                let recent = currentLanguage.flatMap { models.route(for: $0, current: route, sure: false) } ?? route
                selected = models.route(among: verdict.probabilities, current: recent, live: true)
            }
            let replacement = selected.flatMap { $0 != route ? $0 : nil }
            var recognizer: SpeechRecognizer?
            if let replacement { recognizer = await models.load(replacement, explicit: true) }
            guard !Task.isCancelled else { return }
            let loadedRecognizer = recognizer
            let remembered = selected == nil ? nil : sure
            self?.queue.async { [weak self] in
                guard let self, !self.finished, !self.cancelled.with({ $0 }) else { return }
                self.languageTask = nil
                if let remembered { self.models.rememberDictationLanguage(remembered) }
                if let replacement, let loadedRecognizer { self.replayFile(loadedRecognizer, route: replacement) }
                self.complete(nil)
            }
        }
    }

    private func replayFile(_ recognizer: SpeechRecognizer, route: SpeechRoute) {
        var words: [SpeechWord] = []
        let completed = recognizer.transcribe(pcm, route: route) { piece, _ in
            guard !self.cancelled.with({ $0 }) else { return false }
            words.append(contentsOf: piece)
            self.publish(SpeechWord.text(words))
            return true
        }
        if !completed || words.isEmpty { publish(SpeechWord.text(committed + partial)) }
    }

    private func update(_ events: [SpeechEvent]) {
        var changed = false
        for event in events {
            switch event {
            case let .commit(words):
                committed.append(contentsOf: words)
                partial.removeAll(keepingCapacity: true)
                changed = true
            case let .partial(open, tail):
                partial = open + tail
                changed = true
            case let .language(language): currentLanguage = language
            case .endOfUtterance: break
            }
        }
        if changed { publish(SpeechWord.text(committed + partial)) }
    }

    private func publish(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            self.onTranscript?(text)
        }
    }

    private func complete(_ error: ChatDictationError?) {
        teardown()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            self.source.stop()
            self.onLevel = nil
            self.onFinish?(error)
        }
    }

    private func teardown() {
        finished = true
        poll?.cancel()
        starting?.cancel()
        loadTask?.cancel()
        languageTask?.cancel()
        poll = nil
        (starting, loadTask, languageTask) = (nil, nil, nil)
        session = nil
        pcm.removeAll()
    }
}
