import Foundation
import QuartzCore
import MediaPlayerCore
import OnDeviceSpeech
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia

private final class VideoCaptionsState {
    var route: SpeechRoute?
    var problem: String?
    var cuts: [Int: Double] = [:]
    var chunks: [Int: [CaptionWord]] = [:]
    private static var recent: [(AccountRecordId, MediaId, VideoCaptionsState)] = []

    static func cached(account: AccountRecordId, id: MediaId) -> VideoCaptionsState {
        let state = recent.first { $0.0 == account && $0.1 == id }?.2 ?? VideoCaptionsState()
        recent.removeAll { $0.0 == account && $0.1 == id }
        recent.append((account, id, state))
        if recent.count > 8 { recent.removeFirst() }
        return state
    }
}

protocol VideoCaptionSession: AnyObject {}

@available(macOS 10.15, *)
final class VideoCaptionsController: VideoCaptionSession {
    private let source: VideoCaptionsAudioSource
    private let chunks: VideoCaptionsChunks
    private let state: VideoCaptionsState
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
    private var recognizer: SpeechRecognizer?
    private var timer: Foundation.Timer?
    private let timing = VideoCaptionTiming()
    var clock: (() -> (MediaPlayerStatus, CGFloat)?)?
    var display: ((VideoCaptionCue?) -> Void)?
    var notify: ((String) -> Void)?

    init(engine: TelegramEngine, file: FileMediaReference, duration: Double, requested: Bool) {
        let hls = HLSVideoContent.minimizedHLSQuality(file: file, initialQuality: .quality(0)).map {
            VideoCaptionsAudioSource.HLS(file: $0.file, playlist: $0.playlist)
        }
        source = VideoCaptionsAudioSource(engine: engine, userLocation: file.userLocation, file: file, hls: hls)
        state = VideoCaptionsState.cached(account: engine.account.id, id: file.media.fileId)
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

    func start() {
        if let problem = state.problem { fail(problem); return }
        timing.display = { [weak self] cue in self?.display?(cue) }
        settings.set((SpeechModels.shared.changes |> deliverOnMainQueue).start(next: { [weak self] in
            self?.refreshRoute()
        }))
        refreshWords()
        tick()
        guard !stopped else { return }
        let timer = Foundation.Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func refreshRoute() {
        guard let previous = state.route, let language = previous.languages.first,
              let route = SpeechModels.shared.callCaptionRoute(language: language), route != previous else { return }
        cancel()
        if previous.modelKey != route.modelKey { recognizer = nil }
        state.route = route
        state.chunks.removeAll()
        attempts.removeAll()
        refreshWords()
    }

    private func tick() {
        guard let (status, width) = clock?(), status.timestamp.isFinite else { return }
        var time = status.timestamp
        if case .playing = status.status, status.generationTimestamp > 0 {
            time += (CACurrentMediaTime() - status.generationTimestamp) * Double(status.baseRate)
        }
        guard time.isFinite else { return }
        time = min(chunks.duration, max(0, time))
        current = chunks.index(at: time)
        schedule()
        timing.render(at: time, width: width)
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
        if SpeechRecognizer.foregroundSpeechActive {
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
        read.set((source.samples(range: range) |> deliverOnMainQueue).start(next: { [weak self] samples in
            guard let self, self.generation == token else { return }
            guard let samples else { self.finish(index, nil); return }
            self.recognize(samples, start: range.lowerBound, index: index, route: route, token: token)
        }))
    }

    private func identify(_ seconds: Double) {
        job = -1
        let token = generation
        let end = min(chunks.duration, seconds)
        let models = SpeechModels.shared
        let explicit = requested
        guard explicit || models.hasCaptionLanguageModel else { fail(""); return }
        read.set((source.samples(range: 0 ..< end) |> deliverOnMainQueue).start(next: { [weak self] samples in
            guard let self, self.generation == token else { return }
            guard let samples else { self.fail("failed"); return }
            if explicit && !models.hasCaptionLanguageModel { self.notify?("downloading") }
            self.task = Task.detached(priority: .utility) { [weak self] in
                let verdict = await models.languageID(samples, wait: explicit, explicit: explicit)
                guard !Task.isCancelled else { return }
                let language = verdict?.language()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.notify?("")
                    if let language, let route = models.callCaptionRoute(language: language) {
                        self.state.route = route
                        self.job = nil
                        self.schedule()
                    } else if language == nil && seconds < 90 && end < self.chunks.duration {
                        self.identify(90)
                    } else if !models.hasCaptionLanguageModel {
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

    private func recognize(_ samples: [Float], start: Double, index: Int, route: SpeechRoute, token: Int) {
        let chunks = self.chunks
        let cuts = state.cuts
        let models = SpeechModels.shared
        let explicit = requested
        if explicit {
            progress.set((models.callCaptionDownloadProgress(for: route) |> deliverOnMainQueue).start(next: { [weak self] value in
                guard let self, self.generation == token else { return }
                self.notify?(value == nil ? "" : "downloading")
            }))
        }
        let loaded = recognizer
        task = Task.detached(priority: .utility) { [weak self] in
            let model: SpeechRecognizer?
            if let loaded { model = loaded }
            else if explicit { model = await models.load(route, explicit: true) }
            else { model = await models.loadIfInstalled(route) }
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
            let success = model.transcribeVideo(part.samples, route: route) { piece, _ in
                for word in piece where !word.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && word.start.isFinite && word.end.isFinite {
                    if word.join && !words.isEmpty {
                        words[words.count - 1].text += word.text
                        words[words.count - 1].end = part.start + word.end
                    } else {
                        words.append(CaptionWord(text: word.text, start: part.start + word.start, end: part.start + word.end))
                    }
                }
                return !Task.isCancelled && !SpeechRecognizer.foregroundSpeechActive
            }
            let kept = VideoCaptionsChunks.kept(words, lowerCut: lower, upperCut: upper)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                if SpeechRecognizer.foregroundSpeechActive { self.cancel(); return }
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
        schedule()
    }
}
