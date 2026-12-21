import Foundation
import LiveCaptions
import OnDeviceSpeech

protocol CallCaptionsAudioEngine: AnyObject {
    var queue: DispatchQueue { get }
    var tickInterval: TimeInterval { get }
    func receive(speaker: UInt32, sampleRate: Int, samples: Data)
    func tick()
    func close()
}

extension CallCaptionsEngine: CallCaptionsAudioEngine {
    var tickInterval: TimeInterval { 0.5 }

    func receive(speaker: UInt32, sampleRate: Int, samples: Data) {
        queue.async { self.push(speaker: speaker, sampleRate: sampleRate, int16: samples) }
    }
}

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

@available(macOS 10.15, *)
final class CallCaptionsRoutedEngine: CallCaptionsAudioEngine {
    let queue: DispatchQueue
    let tickInterval: TimeInterval = 0.06
    private let pool: CaptionPackPool<String>
    private let routed: RoutedCallCaptions
    private let audioInbox = CallCaptionsAudioInbox()
    private var resamplers: [UInt32: (value: CaptionResampler, lastSeen: TimeInterval)] = [:]

    init(store: SpeechModels,
         autoDetect: Bool, ownLanguage: String?, languages: CaptionLanguages,
         update: @escaping ([CallCaptionsState.Line]) -> Void, failure: @escaping () -> Void) {
        let queue = DispatchQueue(label: "Telegram.CallCaptions.routed", qos: .userInitiated)
        let pool = CaptionPackPool<String>(queue: queue, limit: 5)
        self.queue = queue
        self.pool = pool
        self.routed = RoutedCallCaptions(queue: queue,
                                        autoDetect: autoDetect, ownLanguage: ownLanguage, languages: languages, maximumLines: 2,
                                        now: { ProcessInfo.processInfo.systemUptime }, identify: { pcm, minimum, reply in
            let task = Task.detached(priority: .userInitiated) {
                let speech = Array(SpeechLanguageVerdict.speechOnly(pcm).prefix(30 * CaptionResampler.outputRate))
                guard !Task.isCancelled else { return }
                if Double(speech.count) / Double(CaptionResampler.outputRate) >= minimum {
                    reply(await store.languageID(speech, explicit: true, alreadySpeech: true))
                } else {
                    reply(nil)
                }
            }
            return { task.cancel() }
        }, load: { requested, reply in
            return pool.acquire(requested.modelKey, start: { _, loaded in
                Self.load(requested, store: store, queue: queue, ready: loaded)
            }, complete: reply)
        }, routeFor: { language, current in
            store.route(for: language, current: current)
        }, update: { lines in
            update(lines.map { CallCaptionsState.Line(id: $0.id, speaker: $0.speaker, text: $0.text, isFinal: $0.isFinal) })
        }, failure: failure)
    }

    func installStarting(client: LiveCaptionsClient, route: SpeechRoute) {
        queue.async {
            let provider = Self.provider(client, queue: self.queue)
            self.routed.installStarting(route, pack: CaptionPackLease(open: provider.open, release: {}))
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
            guard var converter = existing?.inputRate == audio.rate ? existing : CaptionResampler(inputRate: audio.rate) else { continue }
            let pcm = converter.process(int16: audio.samples)
            resamplers[key] = (converter, time)
            routed.push(speaker: key, pcm: pcm)
        }
        routed.tick()
    }

    func close() {
        audioInbox.close()
        resamplers.removeAll()
        routed.stop()
        pool.stop()
    }

    private static func provider(_ client: LiveCaptionsClient, queue: DispatchQueue) -> CaptionPackPool<String>.Provider {
        .init(open: { languages, update in
            let codes = SpeechModels.shared.callCaptionCodes(languages, in: client.availableLanguages)
            return OrderedCallCaptionStream(client: client, languages: codes, queue: queue, update: update)
        }, close: {
            client.invalidate()
        })
    }

    private static func load(_ route: SpeechRoute, store: SpeechModels, queue: DispatchQueue,
                             ready: @escaping (CaptionPackPool<String>.Provider?) -> Void) -> () -> Void {
        let pending = PendingPackClient()
        let task = Task.detached(priority: .userInitiated) {
            let files = await store.callCaptionFiles(for: route, explicit: false)
            guard !Task.isCancelled else { return }
            queue.async {
                guard !pending.settled else { return }
                guard let files, let client = LiveCaptionsClient.embedded() else {
                    pending.finish(nil, ready: ready)
                    return
                }
                pending.client = client
                client.load(recognizer: files.recognizer, voiceDetector: files.voiceDetector, threads: CallCaptionsService.threads) { result in
                    queue.async {
                        guard !pending.settled else { return }
                        switch result {
                        case .success:
                            pending.client = nil
                            pending.finish(provider(client, queue: queue), ready: ready)
                        case .failure:
                            pending.finish(nil, ready: ready)
                        }
                    }
                }
            }
        }
        queue.asyncAfter(deadline: .now() + 60) {
            guard !pending.settled else { return }
            task.cancel()
            pending.finish(nil, ready: ready)
        }
        return {
            task.cancel()
            pending.finish(nil, ready: { _ in })
        }
    }
}

private final class PendingPackClient: @unchecked Sendable {
    var client: LiveCaptionsClient?
    private(set) var settled = false

    func finish(_ provider: CaptionPackPool<String>.Provider?, ready: (CaptionPackPool<String>.Provider?) -> Void) {
        guard !settled else { return }
        settled = true
        client?.invalidate()
        client = nil
        ready(provider)
    }
}
