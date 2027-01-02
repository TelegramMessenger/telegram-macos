import Foundation
import LiveCaptions
import OnDeviceSpeech
import TelegramRust

private final class CallCaptionsAudioInbox {
    struct Audio {
        let rate: Int
        var samples: Data
    }

    private let lock = NSLock()
    private var closed = false
    private var pending: [UInt32: Audio] = [:]

    func receive(speaker: UInt32, sampleRate: Int, samples: Data) {
        let sampleSize = MemoryLayout<Int16>.size
        guard (8_000...192_000).contains(sampleRate), !samples.isEmpty, samples.count.isMultiple(of: sampleSize) else { return }
        let capacity = sampleRate * sampleSize * 2
        lock.lock()
        defer { lock.unlock() }
        guard !closed, pending[speaker] != nil || pending.count < 32 else { return }
        var incoming = pending[speaker].flatMap { $0.rate == sampleRate ? $0.samples : nil } ?? Data()
        incoming.append(samples.suffix(capacity))
        if incoming.count > capacity { incoming.removeFirst(incoming.count - capacity) }
        pending[speaker] = Audio(rate: sampleRate, samples: incoming)
    }

    func take() -> [UInt32: Audio] {
        lock.lock()
        defer { lock.unlock() }
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        return batch
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        closed = true
        pending.removeAll()
    }
}

final class CallCaptionsRoutedEngine {
    let queue = DispatchQueue(label: "Telegram.CallCaptions.routed", qos: .userInitiated)
    let tickInterval: TimeInterval = 0.06
    private let store: SpeechModels
    private let languages: CaptionLanguages
    private let update: ([CallCaptionsState.Line]) -> Void
    private let failure: () -> Void
    private let audioInbox = CallCaptionsAudioInbox()
    private var resamplers: [UInt32: (value: CaptionResampler, lastSeen: TimeInterval)] = [:]
    private var rules: UInt64?
    private var starting: LiveCaptionsClient?
    private var models: [UInt64: LiveCaptionsClient] = [:]
    private var streams: [UInt64: LiveCaptionsOrderedStream] = [:]
    private var cancels: [UInt64: () -> Void] = [:]
    private var heard: [UInt32: (start: Int, samples: [Float])] = [:]

    @available(macOS 10.15, *)
    init(store: SpeechModels,
         autoDetect: Bool, ownLanguage: String?, languages: CaptionLanguages,
         update: @escaping ([CallCaptionsState.Line]) -> Void, failure: @escaping () -> Void) {
        (self.store, self.languages, self.update, self.failure) = (store, languages, update, failure)
        var input: [UInt8] = [autoDetect ? 1 : 0, 2]
        Self.append(ownLanguage, to: &input)
        rules = telegram_speech_routing_open(1, input, input.count).object
    }

    func installStarting(client: LiveCaptionsClient, route: SpeechRoute) {
        queue.async {
            self.starting = self.starting ?? client
            self.tell(0) { $0 += route.wire }
        }
    }

    func receive(speaker: UInt32, sampleRate: Int, samples: Data) {
        audioInbox.receive(speaker: speaker, sampleRate: sampleRate, samples: samples)
    }

    func tick() {
        let batch = audioInbox.take()
        let time = ProcessInfo.processInfo.systemUptime
        resamplers = resamplers.filter { time - $0.value.lastSeen <= 6 }
        for (key, audio) in batch.sorted(by: { $0.key < $1.key }) {
            let existing = resamplers[key]?.value
            if existing == nil, resamplers.count == 32 { continue }
            guard let converter = existing?.inputRate == audio.rate ? existing : CaptionResampler(inputRate: audio.rate) else { continue }
            let pcm = converter.process(int16: audio.samples)
            resamplers[key] = (converter, time)
            hear(key, pcm)
        }
        tell(11)
    }

    func close() {
        audioInbox.close()
        resamplers.removeAll()
        if let rules { _ = loom_bridge_free(rules) }
        rules = nil
        cancels.values.forEach { $0() }
        cancels.removeAll()
        streams.values.forEach { $0.abort() }
        streams.removeAll()
        models.values.forEach { $0.invalidate() }
        models.removeAll()
        starting = nil
        heard.removeAll()
    }

    private func hear(_ speaker: UInt32, _ pcm: [Float]) {
        guard rules != nil, !pcm.isEmpty else { return }
        var speaking: UInt8 = 0
        _ = telegram_speech_is_speaking(0, pcm, pcm.count * 4, &speaking, 1)
        heard[speaker, default: (0, [])].samples += pcm
        tell(1) {
            $0.append(littleEndian: speaker)
            $0.append(littleEndian: UInt32(pcm.count))
            $0.append(speaking)
        }
    }

    private func tell(_ event: UInt8, _ details: (inout [UInt8]) -> Void = { _ in }) {
        guard let rules else { return }
        var input: [UInt8] = []
        input.append(littleEndian: rules)
        input.append(littleEndian: ProcessInfo.processInfo.systemUptime.bitPattern)
        input.append(event)
        details(&input)
        var orders = TelegramRustReader(telegram_speech_routing_codes(4, input, input.count).bytes ?? [])
        while let order = orders.u8(), follow(order, &orders) != nil {}
    }

    private func tell(_ event: UInt8, _ id: UInt64, _ events: [CaptionEvent]? = nil) {
        tell(event) {
            $0.append(littleEndian: id)
            if let events { $0 += CaptionEventWire.encode(events) ?? Data(count: 4) }
        }
    }

    private func follow(_ order: UInt8, _ orders: inout TelegramRustReader) -> Void? {
        if [6, 7, 10, 11].contains(order) {
            guard let speaker = orders.u32() else { return nil }
            switch order {
            case 6: tellLanguage(2, of: speaker) { $0.append(littleEndian: speaker) }
            case 7: return orders.string().map { languages.remember($0, source: speaker) }
            case 10: return orders.count().map { heard[speaker]?.samples += repeatElement(0, count: $0) }
            default: return orders.u64().map { forget(speaker, until: $0) }
            }
        } else if order < 12 {
            guard let id = orders.u64() else { return nil }
            switch order {
            case 0: return orders.string().map { load($0, as: id) }
            case 1:
                cancels.removeValue(forKey: id)?()
                models.removeValue(forKey: id)?.invalidate()
            case 2:
                guard let model = orders.u64(), let count = orders.count() else { return nil }
                open(id, on: models[model] ?? starting, (0 ..< count).compactMap { _ in orders.string() })
            case 3:
                let parts = sound(&orders).parts
                streams[id]?.decode(parts.flatMap { $0 }) { [weak self] events in
                    guard let self, let events else { return }
                    self.queue.async { self.tell(9, id, events) }
                }
            case 4:
                streams[id]?.finish { [weak self] events in
                    guard let self else { return }
                    self.queue.async { self.tell(10, id, events ?? []) }
                }
            case 5: streams.removeValue(forKey: id)?.abort()
            case 8:
                guard let seconds = orders.f64() else { return nil }
                let (speaker, parts) = sound(&orders)
                identify(id, speaker, parts, minimum: seconds)
            default: cancels.removeValue(forKey: id)?()
            }
        } else if order == 12 {
            guard let count = orders.count() else { return nil }
            update((0 ..< count).compactMap { _ in
                guard let id = orders.word(Int64.self), let speaker = orders.u32(), let isFinal = orders.u8(), let text = orders.string() else { return nil }
                return CallCaptionsState.Line(id: id, speaker: speaker, text: text, isFinal: isFinal != 0)
            })
        } else {
            close()
            failure()
        }
        return ()
    }

    private func sound(_ orders: inout TelegramRustReader) -> (speaker: UInt32, parts: [ArraySlice<Float>]) {
        guard let speaker = orders.u32(), let count = orders.count() else { return (0, []) }
        return (speaker, (0 ..< count).compactMap { _ in
            guard let start = orders.u64(), let end = orders.u64(), let track = heard[speaker] else { return nil }
            return track.samples[Int(start) - track.start ..< Int(end) - track.start]
        })
    }

    private func forget(_ speaker: UInt32, until end: UInt64) {
        guard end != .max, let start = heard[speaker]?.start else { return heard[speaker] = nil }
        heard[speaker]?.samples.removeFirst(Int(end) - start)
        heard[speaker]?.start = Int(end)
    }

    private func open(_ id: UInt64, on client: LiveCaptionsClient?, _ languages: [String]) {
        guard let client else { return }
        let codes = store.callCaptionCodes(languages, in: client.availableLanguages)
        streams[id] = client.openOrderedStream(languages: codes) { [weak self] state in
            guard let self else { return }
            self.queue.async {
                switch state {
                case .ready: self.tell(5, id)
                case .suspended: self.tell(6, id)
                case .reconnected: self.tell(7, id)
                case .failed: self.tell(8, id)
                }
            }
        }
    }

    private func load(_ key: String, as model: UInt64) {
        guard #available(macOS 10.15, *) else { return }
        let task = Task.detached(priority: .userInitiated) { [weak self, store] in
            let files = await store.callCaptionFiles(for: key, explicit: false)
            guard let self, !Task.isCancelled else { return }
            self.queue.async { self.install(files, as: model) }
        }
        cancels[model] = task.cancel
    }

    private func install(_ files: SpeechModelFiles?, as model: UInt64) {
        guard cancels.removeValue(forKey: model) != nil else { return }
        guard let files, let client = LiveCaptionsClient.embedded() else { return loaded(model, false) }
        models[model] = client
        client.load(recognizer: files.recognizer, voiceDetector: files.voiceDetector, threads: CallCaptionsService.threads) { [weak self] result in
            guard let self else { return }
            self.queue.async { self.loaded(model, (try? result.get()) != nil) }
        }
    }

    private func loaded(_ model: UInt64, _ isReady: Bool) {
        tell(4) {
            $0.append(littleEndian: model)
            $0.append(isReady ? 1 : 0)
        }
    }

    private func identify(_ request: UInt64, _ speaker: UInt32, _ parts: [ArraySlice<Float>], minimum: Double) {
        guard #available(macOS 10.15, *) else { return }
        let task = Task.detached(priority: .userInitiated) { [weak self, store] in
            let speech = Array(SpeechLanguageVerdict.speechOnly(parts.flatMap { $0 }).prefix(30 * CaptionResampler.outputRate))
            guard !Task.isCancelled else { return }
            let isEnough = Double(speech.count) / Double(CaptionResampler.outputRate) >= minimum
            let verdict = isEnough ? await store.languageID(speech, explicit: true, alreadySpeech: true) : nil
            guard let self else { return }
            self.queue.async {
                guard self.cancels.removeValue(forKey: request) != nil else { return }
                self.tellLanguage(3, of: speaker, verdict.map { [1] + $0.wire } ?? [0]) { $0.append(littleEndian: request) }
            }
        }
        cancels[request] = task.cancel
    }

    private func tellLanguage(_ event: UInt8, of speaker: UInt32, _ verdict: [UInt8] = [], _ details: (inout [UInt8]) -> Void) {
        let routing = store.captionRouting
        withExtendedLifetime(routing) {
            tell(event) {
                details(&$0)
                Self.append(languages.language(speaker), to: &$0)
                $0.append(littleEndian: routing?.id ?? 0)
                $0 += verdict
            }
        }
    }

    private static func append(_ language: String?, to input: inout [UInt8]) {
        input.append(language == nil ? 0 : 1)
        input.append(counted: (language ?? "").utf8)
    }
}
