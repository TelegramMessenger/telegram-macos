import CCallEngine
import Foundation

public class EngineSession {
    public enum Audio: Equatable {
        case system(input: String, output: String)
        case external(isProcessed: Bool)
    }

    let id: CallEngineID
    let queue: DispatchQueue
    private(set) var isStopped = false
    private var tap: DispatchSourceTimer?

    init(_ id: CallEngineID, queue: DispatchQueue) {
        (self.id, self.queue) = (id, queue)
        let wakes = CallWakes.shared
        wakes.set({ [weak self] in queue.async { self?.readEvents() } }, for: id)
    }

    deinit {
        tap?.cancel()
        CallWakes.shared.set(nil, for: id)
        call_engine_close(id)
    }

    func start(texts: [(CallEngineText, String)], audio: Audio, opusWeights: Data?, camera: CallCamera?) -> Bool {
        var texts = texts
        if case let .system(input, output) = audio { texts += [(.audioInput, input), (.audioOutput, output)] }
        for (text, value) in texts { call_engine_set_text(id, text, value) }
        if let opusWeights { call_engine_set_opus_weights(id, [UInt8](opusWeights), opusWeights.count) }
        return call_engine_start(id, camera?.id ?? 0)
    }

    func stop() {
        isStopped = true
        tapAudio(nil)
        CallWakes.shared.set({ self.queue.async { self.readEvents() } }, for: id)
        call_engine_stop(id)
    }

    func handle(_ event: CallEngineEvent) {}

    public func setMuted(_ isMuted: Bool) { call_engine_set_muted(id, isMuted) }
    public func setAudioInput(_ device: String) { call_engine_set_text(id, .audioInput, device) }
    public func setAudioOutput(_ device: String) { call_engine_set_text(id, .audioOutput, device) }
    public func setCamera(_ camera: CallCamera?) { call_engine_set_capturer(id, camera?.id ?? 0) }

    public func push(captured samples: [Int16]) { call_engine_push_captured(id, samples, samples.count) }

    public func pullPlayed(atMost count: Int) -> [Int16] {
        var samples = [Int16](repeating: 0, count: count)
        samples.removeLast(count - call_engine_pull_played(id, &samples, count))
        return samples
    }

    public func tapAudio(_ handler: ((_ source: UInt32, _ sampleRate: Int, _ samples: Data) -> Void)?) {
        tap?.cancel()
        tap = nil
        call_engine_tap_audio(id, handler != nil && !isStopped)
        guard let handler, !isStopped else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.CallIncomingAudio", qos: .userInitiated))
        timer.schedule(deadline: .now() + .milliseconds(40), repeating: .milliseconds(40), leeway: .milliseconds(10))
        timer.setEventHandler { [id] in
            for chunk in Self.tapped(id) { handler(chunk.source, chunk.sampleRate, chunk.samples) }
        }
        tap = timer
        timer.resume()
    }

    private static func tapped(_ id: CallEngineID) -> [(source: UInt32, sampleRate: Int, samples: Data)] {
        var result: [(source: UInt32, sampleRate: Int, samples: Data)] = []
        var bytes = [UInt8](repeating: 0, count: 960)
        while true {
            let next = call_engine_next_tapped(id, &bytes, 960)
            guard next.byteCount > 0 else { return result }
            let last = result.lastIndex { $0.source == next.source }
            if let last, result[last].sampleRate == next.sampleRate {
                result[last].samples += bytes.prefix(next.byteCount)
            } else {
                result.append((next.source, Int(next.sampleRate), Data(bytes.prefix(next.byteCount))))
            }
        }
    }

    func bytes(of event: CallEngineEvent) -> Data {
        var bytes = [UInt8](repeating: 0, count: event.byteCount)
        let count = call_engine_event_bytes(id, &bytes, event.byteCount)
        return Data(bytes.prefix(count))
    }

    private func readEvents() {
        var event = CallEngineEvent()
        while call_engine_next_event(id, &event) {
            if event.kind == .stopped { CallWakes.shared.set(nil, for: id) }
            if !isStopped || event.kind == .stopped { handle(event) }
        }
    }
}
