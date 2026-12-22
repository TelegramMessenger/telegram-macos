import Foundation
@_exported import LiveCaptionsContract

public protocol CaptionStreamSink: AnyObject {
    func append(_ samples: [Float])
    func close()
}

public protocol CaptionStreamProvider: AnyObject {
    func openCaptionStream(languages: [String], handler: @escaping ([CaptionEvent]) -> Void) -> CaptionStreamSink
}

public struct CallCaptionLine: Equatable {
    public let id: Int64
    public let speaker: UInt32
    public var text: String
    public var isFinal: Bool
    public var language: String?
    public var updatedAt: Double
}

public final class CallCaptionsEngine {
    public struct Configuration {
        public enum Presentation: Equatable {
            case history
            case latestBySpeaker
        }
        public var presentation: Presentation = .history
        public var maximumStreams = 3
        public var voiceThreshold: Float = 0.006
        public var prerollSeconds = 0.4
        public var idleCloseSeconds = 12.0
        public var evictAfterSeconds = 2.0
        public var finalLineLifetime = 6.0
        public var openLineLifetime = 4.0
        public var maximumLines = 3
        public var maximumLineLength = 240
        public var silenceFillAfterSeconds = 0.3

        public init() {
        }
    }

    private final class Speaker {
        var resampler: CaptionResampler?
        var preroll: [Float] = []
        var stream: CaptionStreamSink?
        var streamToken: UUID?
        var lastVoice: Double = -.infinity
        var lastAudio: Double = -.infinity
        var lastPCM: Double = -.infinity
        var lineId: Int64?
        var language: String?

        func discardExpiredInput(at time: Double, after interval: Double) {
            guard stream == nil, time - lastPCM >= interval else { return }
            resampler = nil
            preroll.removeAll()
        }
    }

    public let queue: DispatchQueue
    private let provider: CaptionStreamProvider
    private let languages: [String]
    private let configuration: Configuration
    private let now: () -> Double
    private let update: ([CallCaptionLine]) -> Void
    private var speakers: [UInt32: Speaker] = [:]
    private var lines: [CallCaptionLine] = []
    private var published: [CallCaptionLine] = []
    private var nextId: Int64 = 1
    private var closed = false

    public init(provider: CaptionStreamProvider, languages: [String], configuration: Configuration = Configuration(), queue: DispatchQueue = DispatchQueue(label: "CallCaptionsEngine", qos: .userInitiated), now: @escaping () -> Double = { Date.timeIntervalSinceReferenceDate }, update: @escaping ([CallCaptionLine]) -> Void) {
        self.provider = provider
        self.languages = languages
        self.configuration = configuration
        self.queue = queue
        self.now = now
        self.update = update
    }

    var openStreamCount: Int {
        dispatchPrecondition(condition: .onQueue(self.queue))
        return self.speakers.values.filter { $0.stream != nil }.count
    }

    public func push(speaker key: UInt32, sampleRate: Int, int16 samples: Data) {
        dispatchPrecondition(condition: .onQueue(self.queue))
        guard !self.closed, samples.count >= MemoryLayout<Int16>.size else {
            return
        }
        let time = self.now()
        let speaker: Speaker
        if let current = self.speakers[key] {
            speaker = current
            speaker.discardExpiredInput(at: time, after: self.configuration.idleCloseSeconds)
        } else {
            speaker = Speaker()
            self.speakers[key] = speaker
        }
        if speaker.resampler?.inputRate != sampleRate {
            speaker.resampler = CaptionResampler(inputRate: sampleRate)
        }
        guard var resampler = speaker.resampler else {
            return
        }
        speaker.lastPCM = time
        let floats = resampler.process(int16: samples)
        speaker.resampler = resampler
        guard !floats.isEmpty else {
            return
        }
        speaker.lastAudio = time
        let voiced = CaptionResampler.rms(floats) >= self.configuration.voiceThreshold
        if voiced {
            speaker.lastVoice = time
        }
        if let stream = speaker.stream {
            stream.append(floats)
            return
        }
        speaker.preroll.append(contentsOf: floats)
        if voiced, self.makeRoom(at: time) {
            self.open(key: key, speaker: speaker)
            return
        }
        let prerollLimit = Int(self.configuration.prerollSeconds * Double(CaptionResampler.outputRate))
        if speaker.preroll.count > prerollLimit {
            speaker.preroll.removeFirst(speaker.preroll.count - prerollLimit)
        }
    }

    public func tick() {
        dispatchPrecondition(condition: .onQueue(self.queue))
        let time = self.now()
        for (key, speaker) in self.speakers {
            if speaker.stream != nil && time - speaker.lastVoice >= self.configuration.idleCloseSeconds {
                self.closeStream(speaker)
            }
            if speaker.streamToken == nil && time - speaker.lastPCM >= self.configuration.idleCloseSeconds {
                self.speakers.removeValue(forKey: key)
            } else {
                speaker.discardExpiredInput(at: time, after: self.configuration.idleCloseSeconds)
            }
        }
        for (_, speaker) in self.speakers {
            guard let stream = speaker.stream, time - speaker.lastAudio >= self.configuration.silenceFillAfterSeconds else {
                continue
            }
            let seconds = min(1.0, time - speaker.lastAudio)
            stream.append([Float](repeating: 0, count: Int(seconds * Double(CaptionResampler.outputRate))))
            speaker.lastAudio = time
        }
        self.publish(at: time)
    }

    public func close() {
        dispatchPrecondition(condition: .onQueue(self.queue))
        self.closed = true
        for (_, speaker) in self.speakers {
            if let stream = speaker.stream {
                speaker.stream = nil
                stream.close()
            }
        }
        self.speakers.removeAll()
        self.lines.removeAll()
        self.publish(at: self.now())
    }

    private func makeRoom(at time: Double) -> Bool {
        let open = self.speakers.values.filter { $0.stream != nil }
        if open.count < self.configuration.maximumStreams {
            return true
        }
        guard let oldest = open.min(by: { $0.lastVoice < $1.lastVoice }), time - oldest.lastVoice >= self.configuration.evictAfterSeconds else {
            return false
        }
        self.closeStream(oldest)
        return true
    }

    private func open(key: UInt32, speaker: Speaker) {
        let token = UUID()
        speaker.streamToken = token
        let stream = self.provider.openCaptionStream(languages: self.languages, handler: { [weak self] events in
            guard let self else {
                return
            }
            self.queue.async {
                self.apply(events, key: key, token: token)
            }
        })
        speaker.stream = stream
        if !speaker.preroll.isEmpty {
            stream.append(speaker.preroll)
            speaker.preroll.removeAll(keepingCapacity: true)
        }
    }

    private func closeStream(_ speaker: Speaker) {
        guard let stream = speaker.stream else {
            return
        }
        speaker.stream = nil
        speaker.preroll.removeAll(keepingCapacity: true)
        stream.close()
    }

    private func apply(_ events: [CaptionEvent], key: UInt32, token: UUID) {
        guard !self.closed, let speaker = self.speakers[key], speaker.streamToken == token else {
            return
        }
        let time = self.now()
        for event in events {
            switch event {
            case let .language(code):
                speaker.language = code
            case let .partial(open, tail):
                let text = CaptionText.join(open + tail)
                guard !text.isEmpty else {
                    continue
                }
                self.setLine(speaker: speaker, key: key, text: text, isFinal: false, time: time)
            case let .commit(words):
                let text = CaptionText.join(words)
                guard !text.isEmpty else {
                    continue
                }
                self.setLine(speaker: speaker, key: key, text: text, isFinal: true, time: time)
                speaker.lineId = nil
            case .endOfTurn:
                break
            }
        }
        self.publish(at: time)
    }

    private func setLine(speaker: Speaker, key: UInt32, text: String, isFinal: Bool, time: Double) {
        let trimmed = self.trim(text)
        if let lineId = speaker.lineId, let index = self.lines.firstIndex(where: { $0.id == lineId }) {
            if self.configuration.presentation != .latestBySpeaker || self.lines[index].text != trimmed {
                self.lines[index].updatedAt = time
            }
            self.lines[index].text = trimmed
            self.lines[index].isFinal = isFinal
            self.lines[index].language = speaker.language
            return
        }
        if self.configuration.presentation == .latestBySpeaker {
            self.lines.removeAll { $0.speaker == key }
        }
        self.nextId += 1
        let line = CallCaptionLine(id: self.nextId, speaker: key, text: trimmed, isFinal: isFinal, language: speaker.language, updatedAt: time)
        self.lines.append(line)
        speaker.lineId = isFinal ? nil : line.id
    }

    private func trim(_ text: String) -> String {
        let limit = self.configuration.maximumLineLength
        guard text.count > limit else {
            return text
        }
        let suffix = text.suffix(limit)
        if let space = suffix.firstIndex(of: " ") {
            return "…" + suffix[suffix.index(after: space)...]
        }
        return "…" + suffix
    }

    private func publish(at time: Double) {
        self.lines.removeAll { line in
            let lifetime = line.isFinal ? self.configuration.finalLineLifetime : self.configuration.openLineLifetime
            return time - line.updatedAt > lifetime
        }
        for (_, speaker) in self.speakers {
            if let lineId = speaker.lineId, !self.lines.contains(where: { $0.id == lineId }) {
                speaker.lineId = nil
            }
        }
        if self.lines.count > self.configuration.maximumLines * 4 {
            self.lines.removeFirst(self.lines.count - self.configuration.maximumLines * 4)
        }
        let visible: [CallCaptionLine]
        switch self.configuration.presentation {
        case .history:
            visible = Array(self.lines.suffix(self.configuration.maximumLines))
        case .latestBySpeaker:
            visible = Array(self.lines.sorted {
                $0.updatedAt == $1.updatedAt ? $0.speaker < $1.speaker : $0.updatedAt > $1.updatedAt
            }.prefix(self.configuration.maximumLines))
        }
        if !visible.elementsEqual(self.published, by: {
            $0.id == $1.id && $0.text == $1.text && $0.isFinal == $1.isFinal
        }) {
            self.published = visible
            self.update(visible)
        }
    }
}
