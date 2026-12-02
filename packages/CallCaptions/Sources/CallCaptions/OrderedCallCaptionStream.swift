import Foundation
import LiveCaptions

final class OrderedCallCaptionStream: RoutedCaptionStream {
    private static let maximumPendingSamples = (60 + 2) * 16_000
    private struct Batch {
        let audio: [Float]
        let maySplit: Bool
    }

    private let queue: DispatchQueue
    private let update: (RoutedCaptionStreamUpdate) -> Void
    private var native: LiveCaptionsOrderedStream?
    private var active = false
    private var awaitingReplay = false
    private var pending: [Batch] = []
    private var pendingSamples = 0
    private var decoding: UUID?
    private var finish: (([CaptionEvent]) -> Void)?

    init(client: LiveCaptionsClient, languages: [String], queue: DispatchQueue, update: @escaping (RoutedCaptionStreamUpdate) -> Void) {
        self.queue = queue
        self.update = update
        self.native = client.openOrderedStream(languages: languages) { [weak self] state in
            queue.async { [weak self] in self?.observe(state) }
        }
    }

    func append(_ pcm: ArraySlice<Float>, maySplit: Bool) {
        guard native != nil, finish == nil, !awaitingReplay else { return }
        guard pendingSamples + pcm.count <= Self.maximumPendingSamples else { fail(); return }
        pending.append(Batch(audio: Array(pcm), maySplit: maySplit))
        pendingSamples += pcm.count
        pump()
    }

    func beginReplay() {
        awaitingReplay = false
    }

    func finish(_ completion: @escaping ([CaptionEvent]) -> Void) -> [Float] {
        guard finish == nil else { return [] }
        finish = completion
        let unsent = pending.flatMap(\.audio)
        discardPending()
        pump()
        return unsent
    }

    func abort() {
        let native = self.native
        self.native = nil
        decoding = nil
        finish = nil
        discardPending()
        native?.abort()
    }

    private func observe(_ state: LiveCaptionsOrderedState) {
        guard native != nil else { return }
        switch state {
        case .ready:
            active = true
            pump()
        case .suspended:
            active = false
            awaitingReplay = true
            decoding = nil
            discardPending()
            if finish != nil { completeFinish([]) }
        case .reconnected:
            active = true
            if finish != nil { completeFinish([]) }
            else { update(.reconnected) }
        case .failed:
            fail()
        }
    }

    private func discardPending() {
        pending.removeAll(keepingCapacity: true)
        pendingSamples = 0
    }

    private func fail() {
        if finish != nil {
            completeFinish([])
        } else {
            abort()
            update(.failed)
        }
    }

    private func completeFinish(_ events: [CaptionEvent]) {
        let completion = self.finish
        abort()
        completion?(events)
    }

    private func pump() {
        guard let native, active, decoding == nil else { return }
        if finish != nil {
            active = false
            native.finish { [weak self] events in
                self?.queue.async { [weak self] in self?.completeFinish(events ?? []) }
            }
            return
        }
        guard !pending.isEmpty else { return }
        let batch = pending.removeFirst()
        pendingSamples -= batch.audio.count
        let token = UUID()
        decoding = token
        native.decode(batch.audio) { [weak self] events in
            self?.queue.async { [weak self] in
                guard let self, self.decoding == token else { return }
                guard let events else { return }
                self.decoding = nil
                self.update(.decoded(events, maySplit: batch.maySplit))
                self.queue.async { [weak self] in self?.pump() }
            }
        }
        queue.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.decoding == token else { return }
            self.fail()
        }
    }
}
