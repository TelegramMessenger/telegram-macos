import Foundation
import PlatformServices
import SwiftSignalKit

package protocol VideoCaptionsRoute: Equatable {
    var languages: [String] { get }
    var modelKey: String { get }
}

package struct VideoCaptionsPiece {
    package let word: CaptionWord
    package let join: Bool

    package init(word: CaptionWord, join: Bool) {
        self.word = word
        self.join = join
    }
}

@available(macOS 10.15, *)
package protocol VideoCaptionsSpeech {
    associatedtype Route: VideoCaptionsRoute
    associatedtype Model

    var changes: Signal<Void, NoError> { get }
    var hasLanguageModel: Bool { get }
    var isInterrupted: Bool { get }

    func language(of samples: [Float], explicit: Bool) async -> String?
    func route(language: String) -> Route?
    func downloadProgress(for route: Route) -> Signal<Double?, NoError>
    func load(_ route: Route, explicit: Bool) async -> Model?
    func transcribe(_ samples: [Float], route: Route, with model: Model, onWords: ([VideoCaptionsPiece]) -> Bool) -> Bool
}

package struct VideoCaptionsClock {
    let timestamp: Double
    let generationTimestamp: Double
    let rate: Double
    let isPlaying: Bool
    let width: CGFloat

    package init(timestamp: Double, generationTimestamp: Double, rate: Double, isPlaying: Bool, width: CGFloat) {
        self.timestamp = timestamp
        self.generationTimestamp = generationTimestamp
        self.rate = rate
        self.isPlaying = isPlaying
        self.width = width
    }
}

private final class VideoCaptionsState<Route> {
    var route: Route?
    var problem: String?
    var cuts: [Int: Double] = [:]
    var chunks: [Int: [CaptionWord]] = [:]
}

package final class VideoCaptionsHistory<Route> {
    private var recent: [(AnyHashable, VideoCaptionsState<Route>)] = []

    package init() {}

    fileprivate func state(_ id: AnyHashable) -> VideoCaptionsState<Route> {
        let state = recent.first { $0.0 == id }?.1 ?? VideoCaptionsState()
        recent.removeAll { $0.0 == id }
        recent.append((id, state))
        if recent.count > 8 { recent.removeFirst() }
        return state
    }
}

@available(macOS 10.15, *)
package final class VideoCaptionsSession<Speech: VideoCaptionsSpeech> {
    private let speech: Speech
    private let samples: (Range<Double>) -> Signal<[Float]?, NoError>
    private let chunks: VideoCaptionsChunks
    private let state: VideoCaptionsState<Speech.Route>
    private let requested: Bool
    private let read = MetaDisposable()
    private let progress = MetaDisposable()
    private let settings = MetaDisposable()
    private var task: Task<Void, Never>?
    private var generation = 0
    private var attempts: [Int: Int] = [:]
    private var current = 0 {
        didSet { if current != oldValue { refreshWords() } }
    }
    private var job: Int?
    private var stopped = false
    private var recognizer: Speech.Model?
    private var timer: Foundation.Timer?
    private let timing: VideoCaptionTiming
    package var clock: (() -> VideoCaptionsClock?)?
    package var display: ((VideoCaptionCue?) -> Void)?
    package var notify: ((String) -> Void)?

    package init(speech: Speech, history: VideoCaptionsHistory<Speech.Route>, id: AnyHashable, duration: Double, requested: Bool,
                 line: @escaping (String, CGFloat) -> VideoCaptionLine, samples: @escaping (Range<Double>) -> Signal<[Float]?, NoError>) {
        self.speech = speech
        self.samples = samples
        timing = VideoCaptionTiming(line: line)
        state = history.state(id)
        chunks = VideoCaptionsChunks(duration: duration)
        self.requested = requested
    }

    deinit {
        timer?.invalidate()
        task?.cancel()
        read.dispose()
        progress.dispose()
        settings.dispose()
    }

    package func start() {
        if let problem = state.problem { fail(problem); return }
        timing.display = { [weak self] cue in self?.display?(cue) }
        settings.set((speech.changes |> deliverOnMainQueue).start(next: { [weak self] in
            self?.refreshRoute()
            self?.update()
        }))
        refreshWords()
        update()
    }

    private func refreshRoute() {
        guard let previous = state.route, let language = previous.languages.first,
              let route = speech.route(language: language), route != previous else { return }
        cancel()
        if previous.modelKey != route.modelKey { recognizer = nil }
        state.route = route
        state.chunks.removeAll()
        attempts.removeAll()
        refreshWords()
    }

    package func update() {
        let clock = clock?()
        if stopped || clock?.isPlaying != true {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let timer = PlatformTimer.runLoop(after: 1.0 / 30, repeats: true) { [weak self] _ in self?.update() }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        guard let clock, clock.timestamp.isFinite else { return }
        var time = clock.timestamp
        if clock.isPlaying, clock.generationTimestamp > 0 {
            time += (PlatformClock.now - clock.generationTimestamp) * clock.rate
        }
        guard time.isFinite else { return }
        time = min(chunks.duration, max(0, time))
        current = chunks.index(at: time)
        schedule()
        timing.render(at: time, width: clock.width)
    }

    private func refreshWords() {
        timing.setWords(((current - 1) ... (current + 1)).flatMap { state.chunks[$0] ?? [] })
    }

    private func cancel() {
        generation += 1
        job = nil
        task?.cancel()
        task = nil
        read.set(nil)
        progress.set(nil)
        if requested { notify?("") }
    }

    private func fail(_ problem: String) {
        stopped = true
        timer?.invalidate()
        cancel()
        if requested { notify?(problem) }
    }

    private func schedule() {
        guard !stopped else { return }
        if speech.isInterrupted {
            if job != nil { cancel() }
            return
        }
        guard let route = state.route else {
            if job == nil { identify(30) }
            return
        }
        let wanted = [current, current + 1].first {
            $0 < chunks.count && state.chunks[$0] == nil && attempts[$0, default: 0] < 3
        }
        guard wanted != job else { return }
        cancel()
        guard let index = wanted else { return }
        job = index
        let token = generation
        let range = chunks.audioRange(index)
        read.set((samples(range) |> deliverOnMainQueue).start(next: { [weak self] samples in
            guard let self, self.generation == token else { return }
            guard let samples else { self.finish(index, nil); return }
            self.recognize(samples, start: range.lowerBound, index: index, route: route, token: token)
        }))
    }

    private func identify(_ seconds: Double) {
        job = -1
        let token = generation
        let end = min(chunks.duration, seconds)
        let speech = self.speech
        let explicit = requested
        guard explicit || speech.hasLanguageModel else { fail(""); return }
        read.set((samples(0 ..< end) |> deliverOnMainQueue).start(next: { [weak self] samples in
            guard let self, self.generation == token else { return }
            guard let samples else { self.fail("failed"); return }
            if explicit && !speech.hasLanguageModel { self.notify?("downloading") }
            self.task = Task.detached(priority: .utility) { [weak self] in
                let language = await speech.language(of: samples, explicit: explicit)
                guard !Task.isCancelled else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.notify?("")
                    if let language, let route = speech.route(language: language) {
                        self.state.route = route
                        self.job = nil
                        self.schedule()
                    } else if language == nil && seconds < 90 && end < self.chunks.duration {
                        self.identify(90)
                    } else if !speech.hasLanguageModel {
                        self.fail("failed")
                    } else {
                        let reason = language == nil ? "noSpeech" : "unsupported"
                        self.state.problem = reason
                        self.fail(reason)
                    }
                }
            }
        }))
    }

    private func recognize(_ samples: [Float], start: Double, index: Int, route: Speech.Route, token: Int) {
        let chunks = self.chunks
        let cuts = state.cuts
        let speech = self.speech
        let explicit = requested
        if explicit {
            progress.set((speech.downloadProgress(for: route) |> deliverOnMainQueue).start(next: { [weak self] value in
                guard let self, self.generation == token else { return }
                self.notify?(value == nil ? "" : "downloading")
            }))
        }
        let loaded = recognizer
        task = Task.detached(priority: .utility) { [weak self] in
            let model: Speech.Model?
            if let loaded { model = loaded } else { model = await speech.load(route, explicit: explicit) }
            guard !Task.isCancelled else { return }
            guard let model else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.fail("failed")
                }
                return
            }
            func cut(_ boundary: Int) -> Double? {
                guard boundary > 0 && boundary < chunks.count else { return nil }
                return cuts[boundary] ?? VideoCaptionsChunks.cut(boundary: chunks.boundary(boundary), samples: samples, start: start)
            }
            let lower = cut(index)
            let upper = cut(index + 1)
            let part = VideoCaptionsChunks.recognized(samples: samples, start: start, lowerCut: lower, upperCut: upper)
            var words: [CaptionWord] = []
            let success = speech.transcribe(part.samples, route: route, with: model) { pieces in
                for piece in pieces {
                    let word = piece.word
                    guard !word.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && word.start.isFinite && word.end.isFinite else { continue }
                    if piece.join && !words.isEmpty {
                        words[words.count - 1].text += word.text
                        words[words.count - 1].end = part.start + word.end
                    } else {
                        words.append(CaptionWord(text: word.text, start: part.start + word.start, end: part.start + word.end))
                    }
                }
                return !Task.isCancelled && !speech.isInterrupted
            }
            let kept = VideoCaptionsChunks.kept(words, lowerCut: lower, upperCut: upper)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                if speech.isInterrupted { self.cancel(); return }
                self.recognizer = model
                self.state.cuts[index] = lower
                self.state.cuts[index + 1] = upper
                self.finish(index, success ? kept : nil)
            }
        }
    }

    private func finish(_ index: Int, _ words: [CaptionWord]?) {
        cancel()
        if let words {
            state.chunks[index] = words.sorted { $0.start < $1.start }
            refreshWords()
        } else {
            attempts[index, default: 0] += 1
            if attempts[index] == 3 && index == current && requested { notify?("failed") }
        }
        update()
    }
}
