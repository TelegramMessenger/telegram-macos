import Foundation
import LiveCaptions
import OnDeviceSpeech
import TelegramRust

enum RoutedCaptionStreamUpdate {
    case decoded([CaptionEvent], maySplit: Bool)
    case reconnected
    case failed
}

protocol RoutedCaptionStream: AnyObject {
    func append(_ pcm: ArraySlice<Float>, maySplit: Bool)
    func beginReplay()
    func finish(_ completion: @escaping ([CaptionEvent]) -> Void) -> [Float]
    func abort()
}

final class CaptionPackLease {
    let open: ([String], @escaping (RoutedCaptionStreamUpdate) -> Void) -> RoutedCaptionStream
    private let release: () -> Void

    init(open: @escaping ([String], @escaping (RoutedCaptionStreamUpdate) -> Void) -> RoutedCaptionStream, release: @escaping () -> Void) {
        self.open = open
        self.release = release
    }

    deinit { release() }
}

final class RoutedCallCaptions {
    typealias Cancel = () -> Void
    typealias Identify = ([Float], Double, @escaping (SpeechLanguageVerdict?) -> Void) -> Cancel
    typealias LoadPack = (SpeechRoute, @escaping (CaptionPackLease?) -> Void) -> Cancel
    private static let sampleRate = 16_000
    private static let decodeBatchSize = 5_120
    private static let prerollLimit = 8_000
    private static let returningAudioLimit = 2 * sampleRate
    private static let historyLimit = 60 * sampleRate
    private static let languageThresholds: [Double] = [1, 2, 5, 10, 20]

    struct Caption: Equatable {
        let id: Int64
        let speaker: UInt32
        let text: String
        let at: Double
        let isFinal: Bool
    }

    private struct RoutePack {
        let route: SpeechRoute
        let lease: CaptionPackLease
    }

    private struct Request {
        let token: UUID
        let cancel: Cancel
    }

    private final class Speaker {
        var preroll: [Float] = []
        var sentence: [Float] = []
        var languageAudio: [Float] = []
        var listening: Request?
        var loading: (SpeechRoute, Request)?
        var installed: RoutePack?
        var using: RoutePack?
        var intended: SpeechRoute?
        var nextWindow = 8_000
        var nextThreshold = 0
        var selection = CaptionLanguageSelection()
        var minimumSpeech = 1.0
        var lastSpeech: Double?
        var lastInput: Double
        var nextSilence: Double
        var stream: RoutedCaptionStream?
        var streamToken: UUID?
        var replayBatches = 0
        var finishDeadline: Double?
        var finishing: Bool { finishDeadline != nil }
        var queuedAfterFinish: [Float] = []
        var returningAudio: [(pcm: [Float], at: Double)] = []
        var returningSampleCount = 0
        var heardEndOfTurn = false
        var confidentEndOfTurn = false
        var committed: [CaptionWord] = []
        var partial: [CaptionWord] = []
        var sentenceShown = false
        var captionId: Int64

        init(time: Double, captionId: Int64) {
            self.captionId = captionId
            self.lastInput = time
            self.nextSilence = time + 0.12
        }

        deinit {
            listening?.cancel()
            loading?.1.cancel()
            stream?.abort()
        }
    }

    let queue: DispatchQueue
    private let identify: Identify
    private let load: LoadPack
    private let routeFor: (String, SpeechRoute) -> SpeechRoute?
    private let shouldDetect: Bool
    private let ownLanguage: String?
    private let now: () -> Double
    private let update: ([Caption]) -> Void
    private let failure: () -> Void
    private var starting: RoutePack?
    private var speakers: [UInt32: Speaker] = [:]
    private var retiring: [UInt32: Speaker] = [:]
    private let languages: CaptionLanguages
    private var displayed: [UInt32: Caption] = [:]
    private var lastDisplayed: [Caption] = []
    private var stopped = false
    private var nextCaptionId: Int64 = 0
    private let maximumLines: Int

    init(queue: DispatchQueue, starting: SpeechRoute? = nil, pack: CaptionPackLease? = nil,
         autoDetect: Bool, ownLanguage: String?, languages: CaptionLanguages, maximumLines: Int = 4, now: @escaping () -> Double,
         identify: @escaping Identify, load: @escaping LoadPack,
         routeFor: @escaping (String, SpeechRoute) -> SpeechRoute?, update: @escaping ([Caption]) -> Void,
         failure: @escaping () -> Void = {}) {
        self.queue = queue
        if let starting, let pack {
            self.starting = RoutePack(route: starting, lease: pack)
        }
        self.shouldDetect = autoDetect
        self.ownLanguage = ownLanguage
        self.languages = languages
        self.maximumLines = maximumLines
        self.now = now
        self.identify = identify
        self.load = load
        self.routeFor = routeFor
        self.update = update
        self.failure = failure
    }

    func installStarting(_ route: SpeechRoute, pack: CaptionPackLease) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !stopped, starting == nil else { return }
        let starting = RoutePack(route: route, lease: pack)
        self.starting = starting
        for (key, speaker) in speakers.sorted(by: { $0.key < $1.key }) where speaker.lastSpeech != nil {
            attachStartingStream(speaker, key: key, starting: starting)
            if shouldDetect { checkLanguage(speaker, key: key) }
        }
    }

    func push(speaker key: UInt32, pcm: [Float]) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !stopped, !pcm.isEmpty else { return }
        let time = now()
        if let old = retiring[key] {
            let capacity = Self.returningAudioLimit - old.returningSampleCount
            let buffered = pcm.prefix(capacity)
            if !buffered.isEmpty {
                old.returningAudio.append((Array(buffered), time))
                old.returningSampleCount += buffered.count
            }
            return
        }
        receive(pcm, speaker: key, at: time)
    }

    private func receive(_ pcm: [Float], speaker key: UInt32, at time: Double) {
        guard let speaker = speakers[key] ?? startSpeaker(key, at: time) else { return }
        speaker.lastInput = time
        speaker.nextSilence = time + 0.12
        var speaking: UInt8 = 0
        _ = telegram_speech_is_speaking(0, pcm, pcm.count * 4, &speaking, 1)
        feed(pcm, speaking: speaking != 0, to: speaker, key: key, time: time)
    }

    func tick() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !stopped else { return }
        let time = now()
        for (key, speaker) in retiring where (speaker.finishDeadline ?? .infinity) <= time {
            completeFinish(speaker, key: key, events: [], abort: true)
        }
        for (key, speaker) in speakers {
            if (speaker.finishDeadline ?? .infinity) <= time {
                completeFinish(speaker, key: key, events: [], abort: true)
            }
            if time - speaker.lastInput > 6 || speaker.lastSpeech.map({ time - $0 >= 6 }) == true {
                if speaker.replayBatches == 0 { retire(key, speaker) }
            } else if speaker.lastSpeech != nil, time >= speaker.nextSilence {
                speaker.nextSilence = time + 0.06
                feed([Float](repeating: 0, count: 960), speaking: false, to: speaker, key: key, time: time)
            }
        }
        publish()
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        stopped = true
        for speaker in Array(speakers.values) + Array(retiring.values) {
            speaker.listening?.cancel()
            speaker.listening = nil
            speaker.loading?.1.cancel()
            speaker.loading = nil
            speaker.stream?.abort()
            speaker.stream = nil
        }
        speakers.removeAll()
        retiring.removeAll()
        displayed.removeAll()
        starting = nil
        publish()
    }

    private func startSpeaker(_ key: UInt32, at time: Double) -> Speaker? {
        guard speakers.count + retiring.count < 32 else { return nil }
        nextCaptionId += 1
        let speaker = Speaker(time: time, captionId: nextCaptionId)
        speakers[key] = speaker
        return speaker
    }

    private func feed(_ pcm: [Float], speaking: Bool, to speaker: Speaker, key: UInt32, time: Double) {
        if speaker.lastSpeech == nil {
            guard speaking, speakers.values.filter({ $0.lastSpeech != nil }).count + retiring.count < 4 else {
                speaker.preroll.append(contentsOf: pcm)
                if speaker.preroll.count > Self.prerollLimit {
                    speaker.preroll.removeFirst(speaker.preroll.count - Self.prerollLimit)
                }
                return
            }
            speaker.sentence = speaker.preroll
            speaker.preroll.removeAll()
        }
        if speaking { speaker.lastSpeech = time }
        if speaker.finishing {
            speaker.queuedAfterFinish.append(contentsOf: pcm.prefix(Self.historyLimit - speaker.queuedAfterFinish.count))
        } else {
            speaker.sentence.append(contentsOf: pcm)
            if speaker.sentence.count > Self.historyLimit {
                speaker.sentence.removeFirst(speaker.sentence.count - Self.historyLimit)
            }
            if speaker.stream == nil, let starting {
                attachStartingStream(speaker, key: key, starting: starting)
            } else if let stream = speaker.stream {
                push(pcm, to: stream)
            }
        }
        if shouldDetect, speaker.nextThreshold < Self.languageThresholds.count {
            speaker.languageAudio.append(contentsOf: pcm.prefix(Self.historyLimit - speaker.languageAudio.count))
            checkLanguage(speaker, key: key)
        }
        if speaker.replayBatches == 0, speaker.heardEndOfTurn, time - (speaker.lastSpeech ?? time) >= 1.6, speaker.partial.isEmpty {
            finish(speaker, key: key)
        }
    }

    private func attachStartingStream(_ speaker: Speaker, key: UInt32, starting: RoutePack) {
        let language = shouldDetect ? languages.language(key) ?? (key == 0 ? ownLanguage : nil) : nil
        replaceStream(speaker, key: key, pack: starting)
        if let language, let route = routeFor(language, starting.route), route != starting.route {
            speaker.intended = route
            request(route, for: speaker, key: key)
        }
    }

    private func replay(_ speaker: Speaker, on stream: RoutedCaptionStream) {
        speaker.replayBatches = (speaker.sentence.count + Self.decodeBatchSize - 1) / Self.decodeBatchSize
        stream.beginReplay()
        push(speaker.sentence, to: stream, replay: true)
    }

    private func push(_ pcm: [Float], to stream: RoutedCaptionStream, replay: Bool = false) {
        for offset in stride(from: 0, to: pcm.count, by: Self.decodeBatchSize) {
            let end = min(offset + Self.decodeBatchSize, pcm.count)
            stream.append(pcm[offset ..< end], maySplit: !replay && end == pcm.count)
        }
    }

    private func checkLanguage(_ speaker: Speaker, key: UInt32) {
        guard let starting, speaker.listening == nil, speaker.languageAudio.count >= speaker.nextWindow else { return }
        let defaultRoute = starting.route
        let lastWindow = speaker.languageAudio.count == Self.historyLimit
        speaker.nextWindow = lastWindow ? .max : min(Self.historyLimit, speaker.languageAudio.count + 8_000)
        let minimum = max(speaker.minimumSpeech, Self.languageThresholds[speaker.nextThreshold])
        let token = UUID()
        let cancel = identify(speaker.languageAudio, minimum) { [weak self, weak speaker] verdict in
            self?.queue.async { [weak self, weak speaker] in
                guard let self, !self.stopped, let speaker, self.speakers[key] === speaker, speaker.listening?.token == token else { return }
                speaker.listening = nil
                if let verdict {
                    speaker.minimumSpeech = verdict.speechSeconds + 0.5
                    if self.applyLanguage(verdict, to: speaker, key: key, defaultRoute: defaultRoute) {
                        while speaker.nextThreshold < Self.languageThresholds.count, verdict.speechSeconds >= Self.languageThresholds[speaker.nextThreshold] {
                            speaker.nextThreshold += 1
                        }
                    }
                }
                if lastWindow || speaker.minimumSpeech > 30 { speaker.nextThreshold = Self.languageThresholds.count }
            }
        }
        speaker.listening = Request(token: token, cancel: cancel)
    }

    private func applyLanguage(_ verdict: SpeechLanguageVerdict, to speaker: Speaker, key: UInt32, defaultRoute: SpeechRoute) -> Bool {
        let current = speaker.using?.route ?? defaultRoute
        guard let route = speaker.selection.route(verdict, remembered: languages.language(key), current: current, resolve: routeFor),
              let language = route.languages.first else { return false }
        languages.remember(language, source: key)
        speaker.intended = route
        guard route != current else { return true }
        if !speaker.finishing, let cached = speaker.installed, cached.route == route {
            replaceStream(speaker, key: key, pack: cached)
        } else if !speaker.finishing, let starting, starting.route == route {
            replaceStream(speaker, key: key, pack: starting)
        } else {
            request(route, for: speaker, key: key)
        }
        return true
    }

    private func request(_ route: SpeechRoute, for speaker: Speaker, key: UInt32) {
        if speaker.installed?.route == route || speaker.loading?.0 == route { return }
        speaker.loading?.1.cancel()
        speaker.installed = nil
        let token = UUID()
        let didLoad: (CaptionPackLease?) -> Void = { [weak self, weak speaker] pack in
            self?.queue.async { [weak self, weak speaker] in
                guard let self, !self.stopped, let speaker, self.speakers[key] === speaker, speaker.loading?.1.token == token else { return }
                speaker.loading = nil
                guard let pack else { return }
                let candidate = RoutePack(route: route, lease: pack)
                speaker.installed = candidate
                if speaker.intended == route, !speaker.finishing {
                    self.replaceStream(speaker, key: key, pack: candidate)
                }
            }
        }
        let cancel: Cancel
        if let starting, route.modelKey == starting.route.modelKey {
            didLoad(starting.lease)
            cancel = {}
        } else {
            cancel = load(route, didLoad)
        }
        speaker.loading = (route, Request(token: token, cancel: cancel))
    }

    private func replaceStream(_ speaker: Speaker, key: UInt32, pack: RoutePack) {
        speaker.stream?.abort()
        speaker.using = pack
        resetWords(speaker)
        let token = UUID()
        speaker.streamToken = token
        let route = pack.route
        let stream = pack.lease.open(route.languages) { [weak self, weak speaker] update in
            self?.queue.async { [weak self, weak speaker] in
                guard let self, !self.stopped, let speaker, speaker.streamToken == token else { return }
                let active = self.speakers[key] === speaker
                guard active || self.retiring[key] === speaker else { return }
                switch update {
                case let .decoded(events, maySplit):
                    if speaker.replayBatches > 0 { speaker.replayBatches -= 1 }
                    self.apply(events, to: speaker)
                    let text = self.display(speaker, key: key)
                    if active, maySplit, speaker.sentence.count >= Self.historyLimit || text.count >= 180
                        || (speaker.confidentEndOfTurn && speaker.partial.isEmpty) {
                        self.finish(speaker, key: key)
                    }
                case .reconnected:
                    guard active, !speaker.finishing, let stream = speaker.stream else { return }
                    self.resetWords(speaker)
                    self.replay(speaker, on: stream)
                case .failed:
                    guard active else { return }
                    if let starting = self.starting, route != starting.route {
                        if speaker.installed?.route == route { speaker.installed = nil }
                        self.replaceStream(speaker, key: key, pack: starting)
                    } else {
                        self.stop()
                        self.failure()
                    }
                }
            }
        }
        speaker.stream = stream
        replay(speaker, on: stream)
    }

    private func finish(_ speaker: Speaker, key: UInt32) {
        guard !speaker.finishing, let stream = speaker.stream else { return }
        speaker.finishDeadline = now() + 2
        let token = speaker.streamToken
        let pending = stream.finish { [weak self, weak speaker] events in
            self?.queue.async { [weak self, weak speaker] in
                guard let self, !self.stopped, let speaker, speaker.streamToken == token, speaker.finishing else { return }
                self.completeFinish(speaker, key: key, events: events, abort: false)
            }
        }
        speaker.queuedAfterFinish = pending.count > Self.historyLimit ? Array(pending.prefix(Self.historyLimit)) : pending
    }

    private func completeFinish(_ speaker: Speaker, key: UInt32, events: [CaptionEvent], abort: Bool) {
        if abort { speaker.stream?.abort() }
        self.apply(events, to: speaker)
        self.display(speaker, key: key, isFinal: true)
        speaker.stream = nil
        speaker.streamToken = nil
        speaker.finishDeadline = nil
        if retiring[key] === speaker {
            retiring.removeValue(forKey: key)
            for item in speaker.returningAudio {
                receive(item.pcm, speaker: key, at: item.at)
            }
            return
        }
        guard speakers[key] === speaker, let pack = speaker.using else { return }
        speaker.sentence = speaker.queuedAfterFinish
        speaker.queuedAfterFinish.removeAll(keepingCapacity: true)
        nextCaptionId += 1
        speaker.captionId = nextCaptionId
        let next = [speaker.installed, starting].compactMap { $0 }.first { $0.route == speaker.intended }
        replaceStream(speaker, key: key, pack: next ?? pack)
    }

    private func retire(_ key: UInt32, _ speaker: Speaker) {
        speaker.listening?.cancel()
        speaker.listening = nil
        speaker.loading?.1.cancel()
        speaker.loading = nil
        speaker.installed = nil
        speakers.removeValue(forKey: key)
        guard speaker.stream != nil else { return }
        retiring[key] = speaker
        finish(speaker, key: key)
    }

    private func apply(_ events: [CaptionEvent], to speaker: Speaker) {
        for event in events {
            switch event {
            case let .commit(words):
                speaker.committed.append(contentsOf: words)
                speaker.partial = []
            case let .partial(open, tail):
                speaker.partial = open + tail
            case let .endOfTurn(_, probability):
                speaker.heardEndOfTurn = true
                if probability > 0.5 { speaker.confidentEndOfTurn = true }
            case .language:
                break
            }
        }
    }

    private func resetWords(_ speaker: Speaker) {
        speaker.committed.removeAll(keepingCapacity: true)
        speaker.partial.removeAll(keepingCapacity: true)
        speaker.heardEndOfTurn = false
        speaker.confidentEndOfTurn = false
        speaker.sentenceShown = false
    }

    @discardableResult
    private func display(_ speaker: Speaker, key: UInt32, isFinal: Bool = false) -> String {
        let text = CaptionText.join(speaker.committed + speaker.partial)
        let previous = displayed[key]
        if !text.isEmpty, !speaker.sentenceShown || previous?.text != text || previous?.isFinal != isFinal {
            let at = speaker.sentenceShown && previous?.text == text ? previous?.at ?? now() : now()
            speaker.sentenceShown = true
            displayed[key] = Caption(id: speaker.captionId, speaker: key, text: text, at: at, isFinal: isFinal)
            publish()
        }
        return text
    }

    private func publish() {
        let time = now()
        displayed = displayed.filter { time - $0.value.at <= 6 }
        let visible = Array(displayed.values.sorted { lhs, rhs in
            lhs.at == rhs.at ? lhs.speaker < rhs.speaker : lhs.at > rhs.at
        }.prefix(maximumLines))
        guard visible != lastDisplayed else { return }
        lastDisplayed = visible
        update(visible)
    }
}
