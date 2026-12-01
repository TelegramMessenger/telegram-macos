import Foundation
import OnDeviceSpeech
import Postbox
import SwiftSignalKit
import TelegramCore

public struct CallCaption: Equatable {
    public let ssrc: UInt32
    public let text: String
}

public final class CallCaptions {
    public typealias AudioSink = (UInt32, Data) -> Void

    public let available: Signal<Bool, NoError>
    private let supported: Bool
    private let requested = ValuePromise(false, ignoreRepeated: true)
    private var enabledValue = false
    private let captions = ValuePromise<[CallCaption]>([], ignoreRepeated: true)
    private let availability = MetaDisposable()
    private let startWorker: () -> AnyObject?
    private var worker: AnyObject?
    private let setAudioSink: (AudioSink?) -> Void

    public var enabled: Signal<Bool, NoError> { requested.get() }
    public var text: Signal<[CallCaption], NoError> { captions.get() }

    init(account: Account, peerId: PeerId?, supported: Bool = true, setAudioSink: @escaping (AudioSink?) -> Void) {
        let captions = self.captions
        self.setAudioSink = setAudioSink
        if #available(macOS 10.15, *) {
            self.supported = supported
            self.available = supported ? SpeechModels.shared.availability : .single(false)
        } else {
            self.supported = false
            self.available = .single(false)
        }
        self.startWorker = {
            guard #available(macOS 10.15, *) else { return nil }
            return CallCaptionWorker(
                startingRoute: { await SpeechModels.shared.startingRoute(account: account, peerId: peerId) },
                render: { captions.set($0) }
            )
        }
        self.availability.set((self.available |> deliverOnMainQueue).start(next: { [weak self] available in
            if !available {
                self?.setEnabled(false)
            }
        }))
    }

    public func setEnabled(_ value: Bool) {
        let value = value && supported && SpeechModels.shared.isAvailable
        guard enabledValue != value else { return }
        enabledValue = value
        if value, #available(macOS 10.15, *), let worker = startWorker() as? CallCaptionWorker {
            self.worker = worker
            setAudioSink { [weak worker] ssrc, data in
                worker?.receive(ssrc: ssrc, data: data)
            }
        } else {
            setAudioSink(nil)
            if #available(macOS 10.15, *), let worker = self.worker as? CallCaptionWorker {
                worker.stop()
            }
            worker = nil
            captions.set([])
        }
        requested.set(value)
    }

    deinit {
        availability.dispose()
        if #available(macOS 10.15, *), let worker = self.worker as? CallCaptionWorker {
            worker.stop()
        }
    }
}

@available(macOS 10.15, *)
private final class CallCaptionWorker {
    private final class Speaker {
        var preRoll: [Float] = []
        var sentenceAudio: [Float] = []
        var languageAudio: [Float] = []
        var committed: [SpeechWord] = []
        var partial: [SpeechWord] = []
        var session: SpeechSession?
        var recognizer: SpeechRecognizer?
        var route: SpeechRoute?
        var lastSpeech: TimeInterval = 0
        var heardEndOfTurn = false
        var pendingEndOfTurn = false
        var sentenceShown = false
        var nextLanguageCheck = 8000
        var nextSpeechThreshold = 0
        var languageCheck: Task<Void, Never>?
        var wantedRoute: SpeechRoute?
        var loadingRoute: SpeechRoute?
        var loadedRoute: (SpeechRoute, SpeechRecognizer)?
        var modelLoad: Task<Void, Never>?
        var lastSeen: TimeInterval = 0

        var active: Bool { lastSpeech != 0 }

        deinit {
            languageCheck?.cancel()
            modelLoad?.cancel()
        }
    }

    private static let sampleRate = 16000
    private static let chunkLength = 5120
    private static let prerollLength = 8000
    private static let silentPoll = [Float](repeating: 0, count: 960)
    private static let languageThresholds: [Double] = [1, 2, 5, 10, 20]
    private static let maximumLanguageAudio = 60 * sampleRate

    private let queue = DispatchQueue(label: "Telegram.CallCaptions", qos: .userInitiated)
    private let timer: DispatchSourceTimer
    private let modelStore = SpeechModels.shared
    private let shouldDetect = SpeechModels.shared.autoDetect
    private let ownLanguage = SpeechModels.shared.lastDictationLanguage
    private let render: ([CallCaption]) -> Void
    private let lock = NSLock()
    private var input: [UInt32: [Float]] = [:]
    private var stopped = false
    private var speakers: [UInt32: Speaker] = [:]
    private var rememberedLanguages: [UInt32: String] = [:]
    private var displayed: [UInt32: (text: String, at: TimeInterval)] = [:]
    private var lastRendered: [CallCaption] = []
    private var starting: (SpeechRoute, SpeechRecognizer)?
    private var initialLoad: Task<Void, Never>?

    init(startingRoute: @escaping () async -> SpeechRoute?, render: @escaping ([CallCaption]) -> Void) {
        self.render = render
        self.timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(60), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()

        let store = modelStore
        initialLoad = Task { [weak self] in
            guard let route = await startingRoute(),
                  let recognizer = await store.load(route, explicit: true),
                  !Task.isCancelled else { return }
            self?.queue.async { [weak self] in
                guard let self, !self.isStopped else { return }
                self.starting = (route, recognizer)
            }
        }
    }

    func receive(ssrc: UInt32, data: Data) {
        guard data.count > 0, data.count.isMultiple(of: MemoryLayout<Float>.stride) else { return }
        let samples = data.withUnsafeBytes { buffer in
            Array(buffer.bindMemory(to: Float.self))
        }
        lock.lock()
        if !stopped, input[ssrc] != nil || input.count < 32 {
            var samplesForSpeaker = input.removeValue(forKey: ssrc) ?? []
            samplesForSpeaker += samples
            if samplesForSpeaker.count > 32000 {
                samplesForSpeaker.removeFirst(samplesForSpeaker.count - 32000)
            }
            input[ssrc] = samplesForSpeaker
        }
        lock.unlock()
    }

    func stop() {
        lock.lock()
        stopped = true
        input.removeAll()
        lock.unlock()
        timer.cancel()
        initialLoad?.cancel()
        queue.async { [self] in
            speakers.removeAll()
            starting = nil
        }
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func poll() {
        lock.lock()
        let batch = input
        input.removeAll(keepingCapacity: true)
        let stopped = self.stopped
        lock.unlock()
        guard !stopped else { return }

        let now = ProcessInfo.processInfo.systemUptime
        for (ssrc, speaker) in speakers where batch[ssrc] == nil {
            if now - speaker.lastSeen > 6 {
                close(ssrc, speaker: speaker, now: now)
                speakers.removeValue(forKey: ssrc)
            } else if speaker.active, now - speaker.lastSeen >= 0.12 {
                update(ssrc, speaker: speaker, samples: Self.silentPoll, speaking: false, now: now)
            }
        }

        for (ssrc, samples) in batch.sorted(by: { $0.key < $1.key }) {
            guard let speaker = speakers[ssrc] ?? newSpeaker(ssrc) else { continue }
            speaker.lastSeen = now
            let rms = sqrt(samples.reduce(Float.zero) { $0 + $1 * $1 } / Float(samples.count))
            update(ssrc, speaker: speaker, samples: samples, speaking: rms >= 400.0 / 32768.0, now: now)
        }

        displayed = displayed.filter { now - $0.value.at <= 6 }
        let captions = displayed.sorted {
            $0.value.at == $1.value.at ? $0.key < $1.key : $0.value.at > $1.value.at
        }.prefix(4).map {
            CallCaption(ssrc: $0.key, text: $0.value.text)
        }
        guard captions != lastRendered else { return }
        lastRendered = captions
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isStopped else { return }
            self.render(captions)
        }
    }

    private func newSpeaker(_ ssrc: UInt32) -> Speaker? {
        guard speakers.count < 32 else { return nil }
        let speaker = Speaker()
        speakers[ssrc] = speaker
        return speaker
    }

    private func update(_ ssrc: UInt32, speaker: Speaker, samples: [Float], speaking: Bool, now: TimeInterval) {
        if !speaker.active {
            guard speaking, speakers.values.lazy.filter(\.active).count < 4 else {
                speaker.preRoll = Array((speaker.preRoll + samples).suffix(Self.prerollLength))
                return
            }
            speaker.sentenceAudio = speaker.preRoll
            speaker.preRoll.removeAll()
        }
        if speaking {
            speaker.lastSpeech = now
        }

        speaker.sentenceAudio += samples
        if speaker.sentenceAudio.count > Self.maximumLanguageAudio {
            speaker.sentenceAudio.removeFirst(speaker.sentenceAudio.count - Self.maximumLanguageAudio)
        }
        if speaker.session == nil {
            setInitialRoute(ssrc, speaker: speaker, now: now)
        } else {
            decode(samples, for: ssrc, speaker: speaker, now: now)
        }

        if shouldDetect, speaker.nextSpeechThreshold < Self.languageThresholds.count,
           speaker.nextLanguageCheck <= Self.maximumLanguageAudio {
            speaker.languageAudio += samples.prefix(Self.maximumLanguageAudio - speaker.languageAudio.count)
            checkLanguage(ssrc, speaker: speaker)
        }

        if speaker.active, now - speaker.lastSpeech >= 6 {
            close(ssrc, speaker: speaker, now: now)
            speakers[ssrc] = nil
        } else if speaker.heardEndOfTurn, now - speaker.lastSpeech >= 1.6, speaker.partial.isEmpty {
            finishSentence(ssrc, speaker: speaker, now: now)
        }
    }

    private func setInitialRoute(_ ssrc: UInt32, speaker: Speaker, now: TimeInterval) {
        guard let starting, speaker.loadingRoute == nil else { return }
        let language = rememberedLanguages[ssrc] ?? (ssrc == 0 ? ownLanguage : nil)
        if let language, let route = modelStore.route(for: language, current: starting.0), route != starting.0 {
            speaker.wantedRoute = route
            requestRoute(route, for: ssrc, speaker: speaker, startingLanguage: true)
        }
        if let loaded = speaker.loadedRoute {
            replay(ssrc, speaker: speaker, route: loaded.0, recognizer: loaded.1, now: now)
        } else {
            replay(ssrc, speaker: speaker, route: starting.0, recognizer: starting.1, now: now)
        }
    }

    private func requestRoute(_ route: SpeechRoute, for ssrc: UInt32, speaker: Speaker, startingLanguage: Bool = false) {
        guard speaker.loadedRoute?.0 != route, speaker.loadingRoute != route else { return }
        speaker.modelLoad?.cancel()
        speaker.loadingRoute = route
        let store = modelStore
        speaker.modelLoad = Task { [weak self, weak speaker] in
            let recognizer = await store.load(route)
            guard !Task.isCancelled else { return }
            self?.queue.async { [weak self, weak speaker] in
                guard let self, !self.isStopped, let speaker, self.speakers[ssrc] === speaker, speaker.loadingRoute == route else { return }
                speaker.loadingRoute = nil
                if let recognizer {
                    speaker.loadedRoute = (route, recognizer)
                    if startingLanguage, speaker.wantedRoute == route {
                        self.replay(ssrc, speaker: speaker, route: route, recognizer: recognizer, now: ProcessInfo.processInfo.systemUptime)
                    }
                }
            }
        }
    }

    private func checkLanguage(_ ssrc: UInt32, speaker: Speaker) {
        guard speaker.languageCheck == nil,
              speaker.languageAudio.count >= speaker.nextLanguageCheck || speaker.languageAudio.count == Self.maximumLanguageAudio else { return }
        let isLastCheck = speaker.languageAudio.count >= Self.maximumLanguageAudio
        speaker.nextLanguageCheck = isLastCheck ? .max : min(Self.maximumLanguageAudio, speaker.languageAudio.count + 8000)
        let audio = speaker.languageAudio
        let threshold = Self.languageThresholds[speaker.nextSpeechThreshold]
        let store = modelStore

        speaker.languageCheck = Task { [weak self, weak speaker] in
            let speech = SpeechLanguageVerdict.speechOnly(audio)
            let speechSeconds = Double(speech.count) / Double(Self.sampleRate)
            let verdict = speechSeconds >= threshold ? await store.languageID(speech, explicit: true, alreadySpeech: true) : nil

            guard !Task.isCancelled else { return }
            self?.queue.async { [weak self, weak speaker] in
                guard let self, !self.isStopped, let speaker, self.speakers[ssrc] === speaker else { return }
                speaker.languageCheck = nil
                if let verdict {
                    while speaker.nextSpeechThreshold < Self.languageThresholds.count,
                          verdict.speechSeconds >= Self.languageThresholds[speaker.nextSpeechThreshold] {
                        speaker.nextSpeechThreshold += 1
                    }
                    self.applyLanguage(verdict, to: ssrc, speaker: speaker)
                }
                if isLastCheck {
                    speaker.nextSpeechThreshold = Self.languageThresholds.count
                }
            }
        }
    }

    private func applyLanguage(_ verdict: SpeechLanguageVerdict, to ssrc: UInt32, speaker: Speaker) {
        guard let language = verdict.language(previous: rememberedLanguages[ssrc]),
              let current = speaker.route ?? starting?.0,
              let route = modelStore.route(for: language, current: current) else { return }

        if rememberedLanguages[ssrc] != nil || rememberedLanguages.count < 256 {
            rememberedLanguages[ssrc] = language
        }
        speaker.wantedRoute = route
        guard route != current else { return }
        if let loaded = speaker.loadedRoute, loaded.0 == route {
            replay(ssrc, speaker: speaker, route: route, recognizer: loaded.1, now: ProcessInfo.processInfo.systemUptime)
        } else if let starting, starting.0 == route {
            replay(ssrc, speaker: speaker, route: route, recognizer: starting.1, now: ProcessInfo.processInfo.systemUptime)
        } else {
            requestRoute(route, for: ssrc, speaker: speaker)
            if speaker.nextSpeechThreshold == Self.languageThresholds.count {
                speaker.nextSpeechThreshold -= 1
            }
        }
    }

    private func replay(_ ssrc: UInt32, speaker: Speaker, route: SpeechRoute, recognizer: SpeechRecognizer, now: TimeInterval) {
        guard let session = recognizer.session(route: route) else { return }
        speaker.session = session
        speaker.recognizer = recognizer
        speaker.route = route
        speaker.committed.removeAll()
        speaker.partial.removeAll()
        speaker.heardEndOfTurn = false
        speaker.pendingEndOfTurn = false
        decode(speaker.sentenceAudio, for: ssrc, speaker: speaker, now: now, maySplit: false)
    }

    private func decode(_ samples: [Float], for ssrc: UInt32, speaker: Speaker, now: TimeInterval, maySplit: Bool = true) {
        guard let session = speaker.session else { return }
        for start in stride(from: 0, to: samples.count, by: Self.chunkLength) {
            apply(session.push(samples[start..<min(start + Self.chunkLength, samples.count)]), speaker: speaker)
        }

        let text = display(ssrc, speaker: speaker, now: now)
        if maySplit, (speaker.pendingEndOfTurn && speaker.partial.isEmpty) || text.count >= 180 || speaker.sentenceAudio.count >= Self.maximumLanguageAudio {
            finishSentence(ssrc, speaker: speaker, now: now)
        }
    }

    private func apply(_ events: [SpeechEvent], speaker: Speaker) {
        for event in events {
            switch event {
            case let .commit(words):
                speaker.committed += words
                speaker.partial = []
            case let .partial(open, tail):
                speaker.partial = open + tail
            case let .endOfUtterance(_, probability):
                speaker.heardEndOfTurn = true
                if probability > 0.5 { speaker.pendingEndOfTurn = true }
            case .language:
                break
            }
        }
    }

    @discardableResult
    private func display(_ ssrc: UInt32, speaker: Speaker, now: TimeInterval) -> String {
        let text = SpeechWord.text(speaker.committed + speaker.partial)
        if !text.isEmpty, !speaker.sentenceShown || displayed[ssrc]?.text != text {
            displayed[ssrc] = (text, now)
            speaker.sentenceShown = true
        }
        return text
    }

    private func finishSentence(_ ssrc: UInt32, speaker: Speaker, now: TimeInterval) {
        if let session = speaker.session {
            apply(session.finish(), speaker: speaker)
            display(ssrc, speaker: speaker, now: now)
        }
        if let route = speaker.route {
            speaker.session = speaker.recognizer?.session(route: route)
        }
        speaker.committed.removeAll()
        speaker.partial.removeAll()
        speaker.sentenceAudio.removeAll(keepingCapacity: true)
        speaker.sentenceShown = false
        speaker.pendingEndOfTurn = false
        speaker.heardEndOfTurn = false
    }

    private func close(_ ssrc: UInt32, speaker: Speaker, now: TimeInterval) {
        if let session = speaker.session {
            apply(session.finish(), speaker: speaker)
            display(ssrc, speaker: speaker, now: now)
        }
        speaker.languageCheck?.cancel()
        speaker.modelLoad?.cancel()
    }
}
