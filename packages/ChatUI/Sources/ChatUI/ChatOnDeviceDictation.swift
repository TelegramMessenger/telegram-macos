import Foundation
import AVFoundation
import OnDeviceSpeech
import Postbox
import SwiftSignalKit
import TelegramCore

@available(macOS 10.15, *)
final class ChatOnDeviceDictation: ChatDictationEngine, @unchecked Sendable {
    var onTranscript: ((String) -> Void)?
    var onLevel: ((CGFloat) -> Void)? {
        didSet { source.onLevel = onLevel }
    }
    var onLanguage: ((String) -> Void)?
    var onFinish: ((ChatDictationError?) -> Void)?

    private let source: ChatDictationRecordingSource
    private let account: Account
    private let peerId: PeerId
    private let models = SpeechModels.shared
    private let queue = DispatchQueue(label: "org.telegram.dictation", qos: .userInitiated)
    private let cancelled = Atomic(value: false)
    private let autoDetect: Bool
    private var stopping = false

    private var poll: DispatchSourceTimer?
    private var starting: Task<Void, Never>?
    private var initialRoute: SpeechRoute?
    private var loadTask: Task<Void, Never>?
    private var loadedRoute: SpeechRoute?
    private var requestedRoute: SpeechRoute?
    private var loadID: UUID?
    private var languageTask: Task<Void, Never>?
    private var session: SpeechSession?
    private var pcm: [Float] = []
    private var cursor = 0
    private var currentLanguage: String?
    private var committed: [SpeechWord] = []
    private var partial: [SpeechWord] = []
    private var schedule = ChatDictationLanguageSchedule()
    private var confirmedLanguage: String?
    private var captureEnded = false
    private var repumpScheduled = false
    private var flushing = false
    private var finished = false

    init(source: ChatDictationRecordingSource, account: Account, peerId: PeerId) {
        self.source = source
        self.account = account
        self.peerId = peerId
        self.autoDetect = models.autoDetect
    }

    func start() {
        source.start { [weak self] buffer in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            self?.queue.async { [weak self] in
                guard let self, !self.finished, !self.cancelled.with({ $0 }) else { return }
                self.pcm.append(contentsOf: samples)
                if self.autoDetect {
                    self.schedule.observe(self.pcm)
                }
            }
        }
        queue.async { [weak self] in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            let poll = DispatchSource.makeTimerSource(queue: self.queue)
            poll.schedule(deadline: .now(), repeating: .milliseconds(40), leeway: .milliseconds(5))
            poll.setEventHandler { [weak self] in
                self?.pump()
            }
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
        onLanguage = nil
        onFinish = nil
        queue.async { [weak self] in
            self?.teardown()
        }
    }

    deinit {
        poll?.cancel()
        starting?.cancel()
        loadTask?.cancel()
        languageTask?.cancel()
    }

    private func findStartingRoute() {
        starting = Task.detached(priority: .userInitiated) { [weak self, models, account, peerId] in
            let route = await models.startingRoute(account: account, peerId: peerId, preferRemembered: true)
            guard !Task.isCancelled else { return }
            self?.queue.async { [weak self] in
                guard let self, !self.finished, !self.cancelled.with({ $0 }) else { return }
                self.starting = nil
                guard let route else {
                    self.complete(.unsupportedLanguage)
                    return
                }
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
                guard let recognizer, let session = recognizer.session(route: route) else {
                    if self.session == nil {
                        if let initialRoute = self.initialRoute, route != initialRoute {
                            self.request(initialRoute)
                        } else {
                            self.complete(.unavailable)
                        }
                    }
                    return
                }
                let replacesSession = self.session != nil
                self.session = session
                self.loadedRoute = route
                self.cursor = 0
                self.committed.removeAll(keepingCapacity: true)
                self.partial.removeAll(keepingCapacity: true)
                if replacesSession {
                    self.publish("")
                }
                self.currentLanguage = route.languages.first
                if let language = self.currentLanguage {
                    self.publish(language: language)
                }
                self.pump()
            }
        }
    }

    private func pump() {
        guard !finished, !flushing, !cancelled.with({ $0 }) else { return }
        if !captureEnded {
            inspectLanguage()
        }
        guard let session, let route = loadedRoute else { return }
        if cursor < pcm.count {
            let end = min(cursor + 5_120, pcm.count)
            let events = session.push(pcm[cursor ..< end])
            cursor = end
            update(events)
            if cursor < pcm.count {
                if !repumpScheduled {
                    repumpScheduled = true
                    queue.async { [weak self] in
                        guard let self else { return }
                        self.repumpScheduled = false
                        self.pump()
                    }
                }
                return
            }
        }
        guard captureEnded, loadTask == nil else { return }
        flushing = true
        poll?.cancel()
        poll = nil
        update(session.finish())
        self.session = nil
        if autoDetect, confirmedLanguage == nil, !pcm.isEmpty {
            finishLanguage(route)
        } else {
            complete(nil)
        }
    }

    private func inspectLanguage() {
        guard autoDetect, languageTask == nil, let route = loadedRoute ?? requestedRoute,
              let minimum = schedule.inspectionMinimum(totalSamples: pcm.count) else { return }
        let snapshot = pcm
        languageTask = Task.detached(priority: .userInitiated) { [weak self, models] in
            let speech = SpeechLanguageVerdict.speechOnly(snapshot)
            guard !Task.isCancelled else { return }
            let verdict = speech.count >= minimum ? await models.languageID(speech, wait: true, explicit: true, alreadySpeech: true) : nil
            guard !Task.isCancelled else { return }
            self?.queue.async { [weak self] in
                guard let self, !self.captureEnded, !self.finished, !self.cancelled.with({ $0 }) else { return }
                self.languageTask = nil
                self.schedule.inspected(speechSamples: speech.count, observedSamples: snapshot.count)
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
            if let replacement {
                recognizer = await models.load(replacement, explicit: true)
            }
            guard !Task.isCancelled else { return }
            let loadedRecognizer = recognizer
            let remembered = selected == nil ? nil : sure
            self?.queue.async { [weak self] in
                guard let self, !self.finished, !self.cancelled.with({ $0 }) else { return }
                self.languageTask = nil
                if let remembered {
                    self.models.rememberDictationLanguage(remembered)
                }
                if let replacement, let loadedRecognizer {
                    self.replayFile(loadedRecognizer, route: replacement)
                }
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
        if completed, !words.isEmpty {
            if let language = route.languages.first {
                publish(language: language)
            }
        } else {
            publish(SpeechWord.text(committed + partial))
        }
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
            case let .language(language):
                currentLanguage = language
                publish(language: language)
            case .endOfUtterance:
                break
            }
        }
        if changed {
            publish(SpeechWord.text(committed + partial))
        }
    }

    private func publish(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            self.onTranscript?(text)
        }
    }

    private func publish(language: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            self.onLanguage?(language)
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
        poll = nil
        starting?.cancel()
        starting = nil
        loadTask?.cancel()
        loadTask = nil
        languageTask?.cancel()
        languageTask = nil
        session = nil
        pcm.removeAll()
    }
}

struct ChatDictationLanguageSchedule {
    private static let checkpoints = [16_000, 32_000, 80_000, 160_000]
    private static let frameSize = 480
    private static let pauseFrames = 10
    private var nextCheckpoint = 0
    private var nextInspectionSample = checkpoints[0]
    private var frameCount = 0
    private var energies = [Int](repeating: 0, count: 81)
    private var lastVoiceFrame: Int?
    private var pendingPause = false

    mutating func observe(_ pcm: [Float]) {
        let completeFrames = pcm.count / Self.frameSize
        while frameCount < completeFrames {
            let start = frameCount * Self.frameSize
            var squared: Float = 0
            for sample in pcm[start ..< start + Self.frameSize] {
                squared += sample * sample
            }
            let energy = 10 * log10(squared / Float(Self.frameSize) + 1e-12)
            let bin = Int(min(80, max(0, floor(energy) + 80)))
            energies[bin] += 1
            let percentile = frameCount / 10
            var cumulative = 0
            var noise = 0
            while noise < 80 {
                cumulative += energies[noise]
                if cumulative > percentile { break }
                noise += 1
            }
            if energy > Float(max(-55, noise - 80 + 12)) {
                lastVoiceFrame = frameCount
            } else if let lastVoiceFrame, frameCount - lastVoiceFrame >= Self.pauseFrames {
                pendingPause = true
                self.lastVoiceFrame = nil
            }
            frameCount += 1
        }
    }

    mutating func inspectionMinimum(totalSamples: Int) -> Int? {
        if pendingPause {
            pendingPause = false
            return 8_000
        }
        guard nextCheckpoint < Self.checkpoints.count, lastVoiceFrame != nil, totalSamples >= nextInspectionSample else { return nil }
        return Self.checkpoints[nextCheckpoint]
    }

    mutating func inspected(speechSamples: Int, observedSamples: Int) {
        while nextCheckpoint < Self.checkpoints.count, speechSamples >= Self.checkpoints[nextCheckpoint] {
            nextCheckpoint += 1
        }
        if nextCheckpoint < Self.checkpoints.count {
            nextInspectionSample = observedSamples + max(Self.frameSize, Self.checkpoints[nextCheckpoint] - speechSamples)
        }
    }
}
