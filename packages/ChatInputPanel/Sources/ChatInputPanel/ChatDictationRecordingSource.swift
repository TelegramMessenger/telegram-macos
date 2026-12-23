import Foundation
import SwiftSignalKit
import OpusBinding
import TelegramMedia

final class ChatDictationRecordingSource: ChatDictationSource {
    private static let sampleRate: Double = 48000
    private static let readCapacity = 4800

    let sampleRate: Double
    var onLevel: ((CGFloat) -> Void)?
    var onEnded: (() -> Void)?

    private let audio: ChatVoiceTranscription.Audio
    private let tapID = UUID()
    private let queue = Queue(name: "ChatDictationRecordingSource")
    private let disposable = MetaDisposable(), finishDisposable = MetaDisposable()

    private var consume: (([Float]) -> Void)?
    private var snapshotFed = false
    private var pending: [Data] = []
    private var decimator = ChatDictationPCMDecimator()
    private var stopped = false

    init(audio: ChatVoiceTranscription.Audio) {
        self.audio = audio
        switch audio {
        case .recording: sampleRate = 16_000
        case .clip: sampleRate = Self.sampleRate
        }
    }

    deinit {
        disposable.dispose()
        finishDisposable.dispose()
    }

    public func start(_ consume: @escaping ([Float]) -> Void) {
        let queue = self.queue
        switch audio {
        case let .recording(recorder):
            queue.async { [self] in self.consume = consume }
            let tap: (Data) -> Void = { [weak self] data in
                queue.async { self?.receive(data) }
            }
            disposable.set((recorder.beginPCMTap(id: tapID, tap) |> deliverOn(queue)).start(next: { [weak self] snapshot in
                guard let self else { return }
                self.feed(snapshot: snapshot, trimRange: nil)
            }))
        case let .clip(clip, trimRange):
            let samples = trimRange.map { Int(($0.lowerBound * ChatDictationRecordingSource.sampleRate).rounded()) ..< Int(($0.upperBound * ChatDictationRecordingSource.sampleRate).rounded()) }
            queue.async { [self] in
                self.consume = consume
                self.feed(snapshot: clip, trimRange: samples)
                if !self.stopped {
                    DispatchQueue.main.async { [weak self] in self?.onEnded?() }
                }
            }
        }
    }

    public func finish(_ completion: @escaping () -> Void) {
        switch audio {
        case let .recording(recorder):
            finishDisposable.set((recorder.finishPCMTap(id: tapID) |> deliverOn(queue)).start(next: { [weak self] tail in
                guard let self, !self.stopped else { return }
                self.receive(tail)
                self.close()
                DispatchQueue.main.async(execute: completion)
            }))
        case .clip:
            queue.async {
                guard !self.stopped else { return }
                self.close()
                DispatchQueue.main.async(execute: completion)
            }
        }
    }

    func stop() {
        if case let .recording(recorder) = audio { recorder.endPCMTap(id: tapID) }
        disposable.set(nil)
        finishDisposable.set(nil)
        queue.async { self.close() }
    }

    private func close() {
        stopped = true
        consume = nil
        pending = []
    }

    private func receive(_ data: Data) {
        guard !stopped else { return }
        if snapshotFed { emitLive(data) } else { pending.append(data) }
    }

    private func feed(snapshot: Data?, trimRange: Range<Int>?) {
        guard !stopped else { return }
        if let snapshot, !snapshot.isEmpty { decode(snapshot, trimRange: trimRange) }
        snapshotFed = true
        let pending = self.pending
        self.pending = []
        for data in pending { emitLive(data) }
    }

    private func decode(_ snapshot: Data, trimRange: Range<Int>?) {
        let path = temporaryMediaPath("transcription", "ogg")
        let url = URL(fileURLWithPath: path)
        guard (try? snapshot.write(to: url)) != nil else { return }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let reader = OggOpusReader(path: path) else { return }
        let capacity = ChatDictationRecordingSource.readCapacity
        var samples = [Int16](repeating: 0, count: capacity)
        var position = 0
        while !stopped {
            let count = Int(reader.read(&samples, bufSize: Int32(samples.count)))
            if count <= 0 || count > capacity { break }
            var lower = 0
            var upper = count
            if let trimRange {
                lower = max(0, trimRange.lowerBound - position)
                upper = min(count, trimRange.upperBound - position)
            }
            if lower < upper, let buffer = makeBuffer(samples[lower ..< upper]) { consume?(buffer) }
            position += count
            if let trimRange, position >= trimRange.upperBound { break }
        }
    }

    private func emitLive(_ data: Data) {
        guard let buffer = makeBuffer(ChatDictationPCM.samples(of: data)[...]) else { return }
        consume?(buffer)
        let level = ChatDictationPCM.level(of: buffer)
        DispatchQueue.main.async { [weak self] in self?.onLevel?(level) }
    }

    private func makeBuffer(_ samples: ArraySlice<Int16>) -> [Float]? {
        var buffer: [Float] = []
        if sampleRate == Self.sampleRate {
            buffer = samples.map { Float($0) / 32768 }
        } else {
            buffer.reserveCapacity((samples.count + decimator.remaining) / 3)
            decimator.append(samples) { buffer.append($0) }
        }
        return buffer.isEmpty ? nil : buffer
    }
}
