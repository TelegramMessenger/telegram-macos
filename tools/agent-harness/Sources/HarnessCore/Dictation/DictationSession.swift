import Foundation

public struct DictationSessionTiming: Equatable, Sendable {
    public var revealGrace = 40 * DictationClock.millisecond
    public var minimumHold = DictationGesture.minimumHold
    public var preRoll = 450 * DictationClock.millisecond
    public var tail = 200 * DictationClock.millisecond
    public var tailSlack = 100 * DictationClock.millisecond
    public var doneToneAfterStop = 2 * DictationClock.second
    public var silenceThreshold: Float = -50
    public var recognitionMinimum = 20 * DictationClock.second
    public var recognitionFactor = 2.0
    public var whisperSlack = 25 * DictationClock.second

    public init() {
    }

    public func recognitionWatchdog(engine: DictationEngineKind, samples: Int) -> UInt64 {
        if engine == .whisper {
            return max(recognitionMinimum, UInt64(WhisperVMRecognizer.timeout(samples: samples) * Double(DictationClock.second))) + whisperSlack
        }
        return max(recognitionMinimum, UInt64(Double(DictationAudioFormat.nanoseconds(samples: samples)) * recognitionFactor))
    }
}

public struct DictationSessionOptions: Equatable, Sendable {
    public var warm: Bool
    public var sounds: Bool
    public var timing: DictationSessionTiming

    public init(warm: Bool = true, sounds: Bool = true, timing: DictationSessionTiming = DictationSessionTiming()) {
        self.warm = warm
        self.sounds = sounds
        self.timing = timing
    }

    public init(settings: DictationSettings) {
        var timing = DictationSessionTiming()
        timing.revealGrace = timing.minimumHold
        self.init(warm: !settings.releaseMicrophoneWhileIdle, sounds: settings.sounds, timing: timing)
    }
}

public enum DictationSessionTimer: String, Equatable, Sendable {
    case reveal
    case intentional
}

public struct DictationClipStats: Equatable, Sendable {
    public var samples: Int
    public var loudestDBFS: Float
    public var voicedSeconds: Double?

    public init(samples: Int, loudestDBFS: Float, voicedSeconds: Double? = nil) {
        self.samples = samples
        self.loudestDBFS = loudestDBFS
        self.voicedSeconds = voicedSeconds
    }

    public var duration: UInt64 {
        DictationAudioFormat.nanoseconds(samples: samples)
    }
}

public enum DictationInsertOutcome: Equatable, Sendable {
    case pasted
    case typed
    case copied
    case skipped(String)
    case failed(String)
}

public enum DictationSessionEvent: Equatable, Sendable {
    case gesture(DictationGestureAction, at: UInt64)
    case menuStart(at: UInt64)
    case menuStop(at: UInt64)
    case menuCancel(at: UInt64)
    case timer(DictationSessionTimer, session: UInt64, at: UInt64)
    case audioOpened(session: UInt64, at: UInt64)
    case audioFailed(session: UInt64, reason: String)
    case captured(session: UInt64, clip: DictationClipStats)
    case recognized(job: UInt64, engine: DictationEngineKind, result: Result<String, DictationRecognitionError>)
    case transcript(session: UInt64, update: DictationTranscriptUpdate)
    case inserted(job: UInt64, outcome: DictationInsertOutcome, at: UInt64)
    case plan(DictationEnginePlan)
    case options(DictationSessionOptions)
}

public enum DictationSessionEffect: Equatable {
    case openMicrophone(session: UInt64)
    case closeMicrophone
    case beginClip(session: UInt64, from: UInt64)
    case captureTail(session: UInt64, through: UInt64, deadline: UInt64)
    case discardClip(session: UInt64)
    case schedule(DictationSessionTimer, session: UInt64, at: UInt64)
    case tone(DictationTone)
    case retractStartTone
    case indicator(DictationIndicatorEvent)
    case beginActivity(session: UInt64)
    case endActivity(session: UInt64)
    case beginRecognizer(session: UInt64, engine: DictationEngineKind)
    case cancelRecognizer(session: UInt64)
    case finishRecognizer(job: UInt64)
    case rerun(job: UInt64, engine: DictationEngineKind)
    case releaseClip(job: UInt64)
    case snapshotTarget(session: UInt64)
    case insert(job: UInt64, text: String)
    case unavailable(String)
    case requestSpeechPermission
    case releaseGesture
    case report(job: UInt64, outcome: DictationSessionOutcome)
    case transcript(session: UInt64, update: DictationTranscriptUpdate)
}

public enum DictationSessionOutcome: Equatable, Sendable {
    case discarded
    case cancelled
    case silent
    case empty
    case inserted(DictationInsertOutcome)
    case failed(String)
}

public struct DictationCapture: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case armed
        case recording
        case finishing
    }

    public var id: UInt64
    public var phase: Phase
    public var pressedAt: UInt64
    public var finishedAt: UInt64?
    public var engine: DictationEngineKind
    public var audioOpen: Bool
    public var intentional = false
    public var revealed = false
    public var startTonePlayed = false
    public var recognizerStarted = false
    public var activity = false
    public var reopened = false
    public var unavailable = false
    public var microphoneRequested = false
    public var cancelled = false
}

public struct DictationJob: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case transcribing
        case ready(String)
        case inserting
    }

    public var id: UInt64
    public var phase: Phase
    public var engine: DictationEngineKind
    public var stoppedAt: UInt64
    public var loudestDBFS: Float
    public var voicedSeconds: Double?
    public var retried = false
}

public struct DictationSessionMachine: Equatable, Sendable {
    public static let microphoneStopped = "The microphone stopped."//TODOLANG

    public private(set) var options: DictationSessionOptions
    public private(set) var plan: DictationEnginePlan
    public private(set) var capture: DictationCapture?
    public private(set) var jobs: [DictationJob] = []
    public private(set) var deferred: [DictationSessionEvent] = []
    private var nextID: UInt64 = 1

    public init(options: DictationSessionOptions = DictationSessionOptions(), plan: DictationEnginePlan = DictationEnginePlan()) {
        self.options = options
        self.plan = plan
    }

    public var isCapturing: Bool {
        capture.map { $0.phase != .finishing } ?? false
    }

    public var isIdle: Bool {
        capture == nil && jobs.isEmpty
    }

    public mutating func handle(_ event: DictationSessionEvent) -> [DictationSessionEffect] {
        var effects: [DictationSessionEffect] = []
        reduce(event, into: &effects)
        return effects
    }

    private mutating func reduce(_ event: DictationSessionEvent, into effects: inout [DictationSessionEffect]) {
        switch event {
        case .gesture(let action, let at):
            if capture?.phase == .finishing, action == .start || !deferred.isEmpty {
                deferred.append(event)
                return
            }
            if capture?.unavailable == true, action != .start {
                if action == .finish, let pressedAt = capture?.pressedAt, DictationGesture.keepsClip(pressedAt: pressedAt, releasedAt: at) {
                    failUnavailable(into: &effects)
                } else {
                    capture = nil
                }
                return
            }
            switch action {
            case .start:
                start(at: at, intentional: false, into: &effects)
            case .finish:
                finish(at: at, into: &effects)
            case .discard:
                discard(into: &effects)
            case .cancel:
                cancel(tone: false, into: &effects)
            case .cancelShortcut:
                cancel(tone: true, into: &effects)
            }
        case .menuStart(let at):
            if capture?.phase == .finishing {
                deferred.append(event)
                return
            }
            if capture?.unavailable == true {
                failUnavailable(into: &effects)
            } else if let capture, capture.phase == .armed {
                promote(at: at, into: &effects)
            } else if capture == nil {
                start(at: at, intentional: true, into: &effects)
            }
        case .menuStop(let at):
            if capture?.phase == .finishing, !deferred.isEmpty {
                deferred.append(event)
                return
            }
            if capture?.unavailable == true {
                failUnavailable(into: &effects)
                return
            }
            finish(at: at, into: &effects)
        case .menuCancel:
            if capture?.phase == .finishing, !deferred.isEmpty {
                deferred.append(event)
                return
            }
            if capture?.unavailable == true {
                capture = nil
                return
            }
            cancel(tone: true, into: &effects)
        case .timer(let timer, let session, let at):
            guard let capture, capture.id == session, capture.phase != .finishing else {
                return
            }
            if capture.unavailable {
                if timer == .intentional {
                    failUnavailable(into: &effects)
                }
                return
            }
            switch timer {
            case .reveal:
                reveal(at: at, into: &effects)
            case .intentional:
                if capture.phase == .armed {
                    promote(at: at, into: &effects)
                }
            }
        case .audioOpened(let session, _):
            guard var capture, capture.id == session, !capture.audioOpen, !capture.unavailable else {
                return
            }
            capture.audioOpen = true
            self.capture = capture
            if capture.intentional {
                playStartToneIfOwed(into: &effects)
            }
        case .audioFailed(let session, let reason):
            audioFailed(session: session, reason: reason, into: &effects)
        case .captured(let session, let clip):
            captured(session: session, clip: clip, into: &effects)
        case .recognized(let id, let engine, let result):
            recognized(job: id, engine: engine, result: result, into: &effects)
        case .transcript(let session, let update):
            if let capture, capture.id == session, capture.recognizerStarted, !capture.unavailable {
                effects.append(.transcript(session: session, update: update))
            } else if let job = jobs.first(where: { $0.id == session }), job.phase == .transcribing, !job.retried, job.engine.isLive {
                effects.append(.transcript(session: session, update: update))
            }
        case .inserted(let id, let outcome, let at):
            inserted(job: id, outcome: outcome, at: at, into: &effects)
        case .plan(let plan):
            self.plan = plan
        case .options(let options):
            self.options = options
        }
    }

    private mutating func start(at: UInt64, intentional: Bool, into effects: inout [DictationSessionEffect]) {
        guard capture == nil else {
            return
        }
        guard let engine = plan.primary else {
            if intentional {
                failUnavailable(into: &effects)
                return
            }
            let id = nextID
            nextID += 1
            capture = DictationCapture(id: id, phase: .armed, pressedAt: at, engine: .whisper, audioOpen: false, unavailable: true)
            effects.append(.schedule(.intentional, session: id, at: at + options.timing.minimumHold))
            return
        }
        let id = nextID
        nextID += 1
        let timing = options.timing
        capture = DictationCapture(id: id, phase: .armed, pressedAt: at, engine: engine, audioOpen: options.warm)
        if jobs.isEmpty {
            effects.append(.snapshotTarget(session: id))
        }
        effects.append(.beginClip(session: id, from: DictationClock.saturating(at, since: timing.preRoll)))
        if intentional {
            promote(at: at, into: &effects)
            return
        }
        effects.append(.schedule(.reveal, session: id, at: at + timing.revealGrace))
        effects.append(.schedule(.intentional, session: id, at: at + timing.minimumHold))
    }

    private mutating func failUnavailable(into effects: inout [DictationSessionEffect]) {
        capture = nil
        effects.append(.indicator(.failed))
        if options.sounds {
            effects.append(.tone(.error))
        }
        effects.append(.unavailable(plan.unavailableReason ?? DictationEnginePlan.appleUnavailable))
        effects.append(.releaseGesture)
    }

    private mutating func reveal(at: UInt64, into effects: inout [DictationSessionEffect]) {
        guard var capture, !capture.revealed else {
            return
        }
        capture.revealed = true
        self.capture = capture
        effects.append(.indicator(.started))
        if capture.audioOpen && (options.warm || capture.intentional) {
            playStartToneIfOwed(into: &effects)
        }
    }

    private mutating func playStartToneIfOwed(into effects: inout [DictationSessionEffect]) {
        guard var capture, !capture.startTonePlayed else {
            return
        }
        capture.startTonePlayed = true
        self.capture = capture
        if options.sounds {
            effects.append(.tone(.start))
        }
    }

    private mutating func promote(at: UInt64, into effects: inout [DictationSessionEffect]) {
        guard var capture, capture.phase == .armed else {
            return
        }
        capture.phase = .recording
        capture.intentional = true
        capture.activity = true
        capture.recognizerStarted = true
        let opensMicrophone = !options.warm && !capture.audioOpen && !capture.microphoneRequested
        if opensMicrophone {
            capture.microphoneRequested = true
        }
        self.capture = capture
        if opensMicrophone {
            effects.append(.openMicrophone(session: capture.id))
        }
        effects.append(.beginActivity(session: capture.id))
        if !capture.revealed {
            reveal(at: at, into: &effects)
        }
        if capture.audioOpen {
            playStartToneIfOwed(into: &effects)
        }
        effects.append(.beginRecognizer(session: capture.id, engine: capture.engine))
    }

    private mutating func finish(at: UInt64, into effects: inout [DictationSessionEffect]) {
        guard let current = capture, current.phase != .finishing else {
            return
        }
        if current.phase == .armed {
            guard options.warm, DictationGesture.keepsClip(pressedAt: current.pressedAt, releasedAt: at) else {
                discard(into: &effects)
                return
            }
            promote(at: at, into: &effects)
        }
        guard var capture, capture.audioOpen else {
            discard(into: &effects)
            return
        }
        capture.phase = .finishing
        capture.finishedAt = at
        capture.activity = false
        self.capture = capture
        if options.sounds {
            effects.append(.tone(.stop))
        }
        let timing = options.timing
        effects.append(.captureTail(session: capture.id, through: at + timing.tail, deadline: at + timing.tail + timing.tailSlack))
        effects.append(.endActivity(session: capture.id))
    }

    private mutating func discard(into effects: inout [DictationSessionEffect]) {
        guard let capture, capture.phase != .finishing else {
            return
        }
        end(capture, into: &effects)
        effects.append(.indicator(.discarded))
        effects.append(.report(job: capture.id, outcome: .discarded))
        closeIdleMicrophone(into: &effects)
    }

    private mutating func cancel(tone: Bool, into effects: inout [DictationSessionEffect]) {
        guard let capture else {
            return
        }
        guard capture.phase != .finishing else {
            if !capture.cancelled {
                self.capture?.cancelled = true
                if tone && options.sounds {
                    effects.append(.tone(.cancel))
                }
            }
            return
        }
        end(capture, into: &effects)
        if tone && options.sounds {
            effects.append(.tone(.cancel))
        }
        effects.append(.indicator(.cancelled))
        effects.append(.report(job: capture.id, outcome: .cancelled))
        closeIdleMicrophone(into: &effects)
    }

    private mutating func end(_ capture: DictationCapture, into effects: inout [DictationSessionEffect]) {
        if capture.startTonePlayed && options.sounds {
            effects.append(.retractStartTone)
        }
        if capture.recognizerStarted {
            effects.append(.cancelRecognizer(session: capture.id))
        }
        effects.append(.discardClip(session: capture.id))
        if capture.activity {
            effects.append(.endActivity(session: capture.id))
        }
        self.capture = nil
    }

    private mutating func audioFailed(session: UInt64, reason: String, into effects: inout [DictationSessionEffect]) {
        guard var capture, capture.id == session, !capture.unavailable else {
            return
        }
        if capture.phase != .finishing, !options.warm, capture.microphoneRequested, !capture.reopened, !capture.audioOpen {
            capture.reopened = true
            self.capture = capture
            effects.append(.openMicrophone(session: session))
            return
        }
        if capture.phase == .finishing {
            return
        }
        end(capture, into: &effects)
        if options.sounds {
            effects.append(.tone(.error))
        }
        effects.append(.indicator(.failed))
        effects.append(.report(job: session, outcome: .failed(reason.isEmpty ? Self.microphoneStopped : reason)))
        effects.append(.releaseGesture)
        closeIdleMicrophone(into: &effects)
    }

    private mutating func captured(session: UInt64, clip: DictationClipStats, into effects: inout [DictationSessionEffect]) {
        guard let capture, capture.id == session, capture.phase == .finishing else {
            return
        }
        self.capture = nil
        if capture.cancelled {
            effects.append(.cancelRecognizer(session: session))
            effects.append(.discardClip(session: session))
            effects.append(.indicator(.cancelled))
            effects.append(.report(job: session, outcome: .cancelled))
        } else if clip.samples == 0 || clip.loudestDBFS < options.timing.silenceThreshold {
            effects.append(.cancelRecognizer(session: session))
            effects.append(.discardClip(session: session))
            effects.append(.indicator(.discarded))
            effects.append(.report(job: session, outcome: .silent))
        } else {
            jobs.append(DictationJob(id: session, phase: .transcribing, engine: capture.engine, stoppedAt: capture.finishedAt ?? capture.pressedAt, loudestDBFS: clip.loudestDBFS, voicedSeconds: clip.voicedSeconds))
            effects.append(.indicator(.submitted(job: session)))
            effects.append(.finishRecognizer(job: session))
        }
        closeIdleMicrophone(into: &effects)
        replayDeferred(into: &effects)
    }

    private mutating func replayDeferred(into effects: inout [DictationSessionEffect]) {
        while !deferred.isEmpty, capture?.phase != .finishing {
            let event = deferred.removeFirst()
            reduce(event, into: &effects)
        }
    }

    private mutating func closeIdleMicrophone(into effects: inout [DictationSessionEffect]) {
        if !options.warm && capture == nil && deferred.isEmpty {
            effects.append(.closeMicrophone)
        }
    }

    private mutating func recognized(job id: UInt64, engine: DictationEngineKind, result: Result<String, DictationRecognitionError>, into effects: inout [DictationSessionEffect]) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].phase == .transcribing, jobs[index].engine == engine else {
            return
        }
        let job = jobs[index]
        if case .failure(.permissionUndetermined) = result {
            effects.append(.requestSpeechPermission)
        }
        switch DictationFallback.decide(engine: engine, result: result, loudestDBFS: job.loudestDBFS, plan: plan, retried: job.retried, voicedSeconds: job.voicedSeconds) {
        case .accept(let text):
            jobs[index].phase = .ready(text)
            flushInserts(into: &effects)
        case .discard:
            jobs.remove(at: index)
            effects.append(.releaseClip(job: id))
            effects.append(.indicator(.jobCompleted(job: id)))
            effects.append(.report(job: id, outcome: .empty))
            flushInserts(into: &effects)
        case .retry(let next):
            jobs[index].engine = next
            jobs[index].retried = true
            effects.append(.rerun(job: id, engine: next))
        case .fail(let error):
            jobs.remove(at: index)
            effects.append(.releaseClip(job: id))
            if options.sounds {
                effects.append(.tone(.error))
            }
            effects.append(.indicator(.jobFailed(job: id)))
            effects.append(.report(job: id, outcome: .failed(error.localizedMessage)))
            flushInserts(into: &effects)
        }
    }

    private mutating func flushInserts(into effects: inout [DictationSessionEffect]) {
        for index in jobs.indices {
            switch jobs[index].phase {
            case .inserting:
                continue
            case .ready(let text):
                jobs[index].phase = .inserting
                effects.append(.releaseClip(job: jobs[index].id))
                effects.append(.insert(job: jobs[index].id, text: text))
            case .transcribing:
                return
            }
        }
    }

    private mutating func inserted(job id: UInt64, outcome: DictationInsertOutcome, at: UInt64, into effects: inout [DictationSessionEffect]) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].phase == .inserting else {
            return
        }
        let job = jobs.remove(at: index)
        switch outcome {
        case .pasted, .typed, .copied:
            effects.append(.indicator(.jobCompleted(job: id)))
            if options.sounds, DictationClock.saturating(at, since: job.stoppedAt) >= options.timing.doneToneAfterStop {
                effects.append(.tone(.done))
            }
        case .skipped:
            effects.append(.indicator(.jobCompleted(job: id)))
        case .failed:
            if options.sounds {
                effects.append(.tone(.error))
            }
            effects.append(.indicator(.jobFailed(job: id)))
        }
        effects.append(.report(job: id, outcome: .inserted(outcome)))
        flushInserts(into: &effects)
    }
}

public struct DictationSessionDependencies {
    public var now: () -> UInt64
    public var schedule: (UInt64, @escaping () -> Void) -> Void
    public var locale: () -> Locale
    public var makeRecognizer: (DictationEngineKind) -> DictationRecognizer?
    public var openMicrophone: () -> Void
    public var closeMicrophone: () -> Void
    public var tone: (DictationTone) -> Void
    public var retractStartTone: () -> Void
    public var indicator: (DictationIndicatorEvent) -> Void
    public var snapshotTarget: (UInt64) -> Void
    public var insert: (UInt64, String, @escaping (DictationInsertOutcome, UInt64) -> Void) -> Void
    public var unavailable: (String) -> Void
    public var requestSpeechPermission: () -> Void
    public var releaseGesture: () -> Void
    public var report: (UInt64, DictationSessionOutcome) -> Void
    public var transcript: (UInt64, DictationTranscriptUpdate) -> Void = { _, _ in }
    public var log: (String) -> Void = { _ in }
    public var captured: (UInt64, [Float]) -> Void = { _, _ in }

    public init(now: @escaping () -> UInt64 = DictationClock.now, schedule: ((UInt64, @escaping () -> Void) -> Void)? = nil, locale: @escaping () -> Locale, makeRecognizer: @escaping (DictationEngineKind) -> DictationRecognizer?, openMicrophone: @escaping () -> Void = {}, closeMicrophone: @escaping () -> Void = {}, tone: @escaping (DictationTone) -> Void = { _ in }, retractStartTone: @escaping () -> Void = {}, indicator: @escaping (DictationIndicatorEvent) -> Void = { _ in }, snapshotTarget: @escaping (UInt64) -> Void = { _ in }, insert: @escaping (UInt64, String, @escaping (DictationInsertOutcome, UInt64) -> Void) -> Void, unavailable: @escaping (String) -> Void = { _ in }, requestSpeechPermission: @escaping () -> Void = {}, releaseGesture: @escaping () -> Void = {}, report: @escaping (UInt64, DictationSessionOutcome) -> Void = { _, _ in }) {
        self.now = now
        self.schedule = schedule ?? { _, _ in }
        self.locale = locale
        self.makeRecognizer = makeRecognizer
        self.openMicrophone = openMicrophone
        self.closeMicrophone = closeMicrophone
        self.tone = tone
        self.retractStartTone = retractStartTone
        self.indicator = indicator
        self.snapshotTarget = snapshotTarget
        self.insert = insert
        self.unavailable = unavailable
        self.requestSpeechPermission = requestSpeechPermission
        self.releaseGesture = releaseGesture
        self.report = report
    }
}

public final class DictationSessionDriver: @unchecked Sendable {
    final class Stream {
        let engine: DictationEngineKind
        let feed: AsyncStream<[Float]>.Continuation
        let task: Task<Result<String, DictationRecognitionError>, Never>
        let recognizer: DictationRecognizer

        init(engine: DictationEngineKind, recognizer: DictationRecognizer, locale: Locale, onUpdate: DictationUpdateHandler? = nil) {
            self.engine = engine
            self.recognizer = recognizer
            recognizer.onUpdate = onUpdate
            let (samples, feed) = AsyncStream<[Float]>.makeStream()
            self.feed = feed
            task = Task.detached(priority: .userInitiated) {
                do {
                    try await recognizer.prepare(locale: locale)
                    recognizer.begin()
                    for await chunk in samples {
                        recognizer.append(chunk)
                    }
                    try Task.checkCancellation()
                    return .success(try await recognizer.finish())
                } catch let error as DictationRecognitionError {
                    return .failure(error)
                } catch {
                    return .failure(.failed(error.localizedDescription))
                }
            }
        }
    }

    public let queue = DispatchQueue(label: "org.telegram.agent-harness.dictation.session", qos: .userInitiated)
    public private(set) var machine: DictationSessionMachine
    private let dependencies: DictationSessionDependencies
    private var recorder = DictationClipRecorder()
    private var streams: [UInt64: Stream] = [:]
    private var clips: [UInt64: [Float]] = [:]
    private var activities: [UInt64: NSObjectProtocol] = [:]
    private var awaitingAudio = Set<UInt64>()
    private var openRequestedAt: UInt64?
    private var stoppedAtLimit = Set<UInt64>()
    public static let maxRecording: UInt64 = 15 * 60 * DictationClock.second
    private var heard: [UInt64: DictationTranscriptUpdate] = [:]
    private var shown: [UInt64: String] = [:]

    public init(machine: DictationSessionMachine = DictationSessionMachine(), dependencies: DictationSessionDependencies) {
        self.machine = machine
        self.dependencies = dependencies
    }

    public static func liveSchedule(queue: DispatchQueue) -> (UInt64, @escaping () -> Void) -> Void {
        { at, work in
            queue.asyncAfter(deadline: DictationClock.dispatchTime(at), execute: work)
        }
    }

    public func send(_ event: DictationSessionEvent) {
        queue.async { [weak self] in
            self?.handle(event)
        }
    }

    public func gesture(_ action: DictationGestureAction, at: UInt64) {
        send(.gesture(action, at: at))
    }

    public func ingest(_ samples: [Float], at start: UInt64) {
        queue.async { [weak self] in
            self?.receive(samples, at: start)
        }
    }

    public func microphoneFailed(_ reason: String) {
        queue.async { [weak self] in
            guard let self, let id = self.machine.capture?.id else {
                return
            }
            self.handle(.audioFailed(session: id, reason: reason))
        }
    }

    func handle(_ event: DictationSessionEvent) {
        dispatchPrecondition(condition: .onQueue(queue))
        for effect in machine.handle(event) {
            run(effect)
        }
    }

    private func receive(_ samples: [Float], at start: UInt64) {
        if !awaitingAudio.isEmpty, let requested = openRequestedAt {
            openRequestedAt = nil
            dependencies.log("dictation microphone heard its first audio \(DictationClock.saturating(dependencies.now(), since: requested) / DictationClock.millisecond) ms after the shortcut opened it")
        }
        for id in awaitingAudio.sorted() {
            awaitingAudio.remove(id)
            handle(.audioOpened(session: id, at: start))
        }
        for event in recorder.ingest(samples, at: start) {
            clipEvent(event)
        }
        let now = dependencies.now()
        if let capture = machine.capture, capture.phase == .recording, !stoppedAtLimit.contains(capture.id), DictationClock.saturating(now, since: capture.pressedAt) >= DictationSessionDriver.maxRecording {
            stoppedAtLimit.insert(capture.id)
            dependencies.log("dictation stopped itself after \(DictationSessionDriver.maxRecording / DictationClock.second / 60) minutes of recording")
            handle(.menuStop(at: now))
            dependencies.releaseGesture()
        }
    }

    private func clipEvent(_ event: DictationClipEvent) {
        switch event {
        case .samples(let id, let samples):
            streams[id]?.feed.yield(samples)
        case .finished(let clip):
            clips[clip.id] = clip.samples
            dependencies.captured(clip.id, clip.samples)
            handle(.captured(session: clip.id, clip: clip.stats))
        case .failed(let id):
            if let capture = machine.capture, capture.id == id, capture.phase == .finishing {
                handle(.captured(session: id, clip: DictationClipStats(samples: 0, loudestDBFS: -120)))
            } else {
                handle(.audioFailed(session: id, reason: DictationSessionMachine.microphoneStopped))
            }
        }
    }

    private func run(_ effect: DictationSessionEffect) {
        switch effect {
        case .openMicrophone(let id):
            recorder.reset()
            awaitingAudio.insert(id)
            openRequestedAt = dependencies.now()
            dependencies.openMicrophone()
        case .closeMicrophone:
            awaitingAudio.removeAll()
            openRequestedAt = nil
            dependencies.closeMicrophone()
        case .beginClip(let id, let from):
            _ = recorder.begin(id, from: from)
        case .captureTail(let id, let through, let deadline):
            let releasedAt = DictationClock.saturating(through, since: machine.options.timing.tail)
            if let event = recorder.finish(id, releasedAt: releasedAt, through: through, deadline: deadline) {
                clipEvent(event)
            } else {
                dependencies.schedule(deadline) { [weak self] in
                    self?.queue.async {
                        guard let self else {
                            return
                        }
                        for event in self.recorder.expire(now: max(self.dependencies.now(), deadline)) {
                            self.clipEvent(event)
                        }
                    }
                }
            }
        case .discardClip(let id):
            recorder.cancel(id)
            clips[id] = nil
        case .schedule(let timer, let id, let at):
            dependencies.schedule(at) { [weak self] in
                self?.queue.async {
                    guard let self else {
                        return
                    }
                    self.handle(.timer(timer, session: id, at: max(self.dependencies.now(), at)))
                }
            }
        case .tone(let tone):
            dependencies.tone(tone)
        case .retractStartTone:
            dependencies.retractStartTone()
        case .indicator(let event):
            dependencies.indicator(event)
        case .beginActivity(let id):
            activities[id] = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Dictating")
        case .endActivity(let id):
            if let activity = activities.removeValue(forKey: id) {
                ProcessInfo.processInfo.endActivity(activity)
            }
        case .beginRecognizer(let id, let engine):
            guard let recognizer = dependencies.makeRecognizer(engine) else {
                return
            }
            let stream = Stream(engine: engine, recognizer: recognizer, locale: dependencies.locale()) { [weak self] update in
                self?.send(.transcript(session: id, update: update))
            }
            streams[id] = stream
            let samples = recorder.samples(id)
            if !samples.isEmpty {
                stream.feed.yield(samples)
            }
        case .cancelRecognizer(let id):
            if let stream = streams.removeValue(forKey: id) {
                stream.recognizer.onUpdate = nil
                stream.feed.finish()
                stream.task.cancel()
                let recognizer = stream.recognizer
                Task.detached {
                    await recognizer.cancel()
                }
            }
        case .finishRecognizer(let id):
            guard let stream = streams[id] else {
                handle(.recognized(job: id, engine: machine.jobs.first { $0.id == id }?.engine ?? .whisper, result: .failure(.unavailable(DictationEnginePlan.appleUnavailable))))
                return
            }
            stream.feed.finish()
            collect(stream, job: id)
            watch(id, engine: stream.engine)
        case .rerun(let id, let engine):
            streams[id]?.recognizer.onUpdate = nil
            streams[id] = nil
            guard let recognizer = dependencies.makeRecognizer(engine) else {
                handle(.recognized(job: id, engine: engine, result: .failure(.unavailable(DictationEnginePlan.whisperUnavailable))))
                return
            }
            let detected = heard[id]?.language.flatMap { $0.isEmpty ? nil : Locale(identifier: $0) }
            heard[id] = nil
            shown[id] = nil
            let stream = Stream(engine: engine, recognizer: recognizer, locale: detected ?? dependencies.locale())
            streams[id] = stream
            stream.feed.yield(clips[id] ?? [])
            stream.feed.finish()
            collect(stream, job: id)
            watch(id, engine: engine)
        case .releaseClip(let id):
            clips[id] = nil
            streams[id] = nil
            heard[id] = nil
            shown[id] = nil
        case .snapshotTarget(let id):
            dependencies.snapshotTarget(id)
        case .insert(let id, let text):
            dependencies.insert(id, text) { [weak self] outcome, at in
                self?.send(.inserted(job: id, outcome: outcome, at: at))
            }
        case .unavailable(let reason):
            dependencies.unavailable(DictationRecognitionError.localizedReason(reason))
        case .requestSpeechPermission:
            dependencies.requestSpeechPermission()
        case .releaseGesture:
            dependencies.releaseGesture()
        case .report(let id, let outcome):
            dependencies.report(id, outcome)
        case .transcript(let id, let update):
            if update.decided {
                heard[id] = update
                let text = DictationShownText.text(of: update)
                if !update.volatile.isEmpty || DictationLiveWords.split(text).count > DictationLiveWords.split(shown[id] ?? "").count {
                    shown[id] = text
                }
            }
            dependencies.transcript(id, update)
        }
    }

    private func watch(_ id: UInt64, engine: DictationEngineKind) {
        let at = dependencies.now() + machine.options.timing.recognitionWatchdog(engine: engine, samples: clips[id]?.count ?? 0)
        dependencies.schedule(at) { [weak self] in
            self?.queue.async {
                self?.expireRecognition(id, engine: engine)
            }
        }
    }

    func expireRecognition(_ id: UInt64, engine: DictationEngineKind) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let job = machine.jobs.first(where: { $0.id == id }), job.phase == .transcribing, job.engine == engine else {
            return
        }
        if let stream = streams.removeValue(forKey: id) {
            stream.recognizer.onUpdate = nil
            stream.feed.finish()
            stream.task.cancel()
            let recognizer = stream.recognizer
            Task.detached {
                await recognizer.cancel()
            }
        }
        handle(.recognized(job: id, engine: engine, result: .failure(.timedOut)))
    }

    private func collect(_ stream: Stream, job id: UInt64) {
        let engine = stream.engine
        let task = stream.task
        Task.detached { [weak self] in
            let result = await task.value
            guard let self else { return }
            self.queue.async {
                self.handle(.recognized(job: id, engine: engine, result: self.rescued(result, job: id, engine: engine)))
            }
        }
    }

    private func rescued(_ result: Result<String, DictationRecognitionError>, job id: UInt64, engine: DictationEngineKind) -> Result<String, DictationRecognitionError> {
        guard engine.isApple, let text = shown[id] ?? heard[id].map(DictationShownText.text(of:)), !text.isEmpty else {
            return result
        }
        switch result {
        case .failure(let error):
            dependencies.log("dictation \(engine.title) failed at the end (\(error.message)); kept the \(text.count) characters it had heard")
            return .success(text)
        case .success(let final):
            guard let rescue = DictationShownText.rescue(final: final, shown: text) else {
                return result
            }
            dependencies.log("dictation \(engine.title) \(rescue.note)")
            return .success(rescue.text)
        }
    }
}

public enum DictationShownText {
    public static func text(of update: DictationTranscriptUpdate) -> String {
        [update.committed, update.volatile].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    public static func rescue(final: String, shown: String) -> (text: String, note: String)? {
        let finalWords = DictationLiveWords.split(final).count
        let shownWords = DictationLiveWords.split(shown).count
        guard shownWords > finalWords else {
            return nil
        }
        if finalWords > 0, let tail = DictationLanguageText.anchoredRemainder(shown, after: final), !tail.trimmingCharacters(in: .whitespaces).isEmpty, shownWords - DictationLiveWords.split(tail).count == finalWords {
            let kept = DictationLiveWords.split(tail).count
            return (final.trimmingCharacters(in: .whitespacesAndNewlines) + tail, "final dropped the last \(kept) of the words it had shown; kept them")
        }
        guard finalWords + 1 < shownWords else {
            return nil
        }
        return (shown, "final kept \(finalWords) of the \(shownWords) words it had shown; kept what it had heard")
    }
}
