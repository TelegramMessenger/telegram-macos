import Foundation

public enum DictationIndicatorEvent: Equatable {
    case reset
    case configure(DotScopeTuning)
    case demoVoice
    case started
    case meter(average: Float, peak: Float)
    case submitted(job: UInt64)
    case transcribing(job: UInt64)
    case processing(job: UInt64)
    case discarded
    case cancelled
    case jobCompleted(job: UInt64)
    case jobCancelled(job: UInt64)
    case jobFailed(job: UInt64)
    case failed

    public static func meter(samples: [Float]) -> DictationIndicatorEvent? {
        if samples.isEmpty {
            return nil
        }
        var sumOfSquares: Float = 0
        var peak: Float = 0
        for sample in samples {
            sumOfSquares += sample * sample
            peak = max(peak, abs(sample))
        }
        return .meter(average: (sumOfSquares / Float(samples.count)).squareRoot(), peak: peak)
    }
}

public struct DotFrame: Equatable {
    public var pose: DotScopePose
    public var tuning: DotScopeTuning
    public var columns: Int
    public var rows: Int
    public var dots: [SIMD2<UInt16>]
}

enum DictationIndicatorPhase: Equatable {
    case hidden
    case recording
    case transcribing
    case completed
    case cancelled
    case failed

    var visibleDuration: Double? {
        switch self {
        case .completed: return DictationIndicatorModel.completedVisible
        case .cancelled: return 0
        case .failed: return DictationIndicatorModel.failedVisible
        default: return nil
        }
    }

    var stage: DotScopeStage? {
        switch self {
        case .recording: return .recording
        case .transcribing: return .processing
        case .completed: return .done
        case .failed: return .failed
        case .hidden, .cancelled: return nil
        }
    }

    static func active(capturing: Bool, pendingJobs: Int) -> DictationIndicatorPhase? {
        if capturing {
            return .recording
        }
        if pendingJobs > 0 {
            return .transcribing
        }
        return nil
    }
}

public struct DictationIndicatorModel {
    static let processingMinimum: Double = 0.2
    static let completedVisible: Double = 0.1
    static let failedVisible: Double = 0.6
    static let fieldEdgeFade: Float = 3

    var phase: DictationIndicatorPhase = .hidden
    var capturing = false
    var jobs: Set<UInt64> = []
    var phaseStarted: Double
    var workingSince: Double
    var completionPending = false
    var scope: DotScopeSimulation
    var stage: DotScopeStage = .recording
    public private(set) var tuning: DotScopeTuning
    public private(set) var island: HUDIsland?
    var loudness = DotScopeLevel.silent
    var demoVoice: Float?
    public private(set) var active = false

    public init(tuning: DotScopeTuning, now: Double) {
        self.tuning = tuning
        phaseStarted = now
        workingSince = now
        scope = DotScopeSimulation(tuning: tuning)
    }

    static func fieldEdge(_ tuning: DotScopeTuning) -> Float {
        let outer = (tuning.height - (tuning.rows - 1) * tuning.spacing) / 2
        if outer < fieldEdgeFade && tuning.rows > 2 {
            return outer + tuning.spacing
        }
        return outer
    }

    public static func fillIsland(_ tuning: DotScopeTuning, _ island: HUDIsland?) -> DotScopeTuning {
        guard let island else { return tuning }
        let pitch = tuning.spacing
        let edge = fieldEdge(tuning)
        let columns = ((island.plateWidth - 2 * edge) / pitch).rounded(.down) + 1
        let width = (columns - 1) * pitch + 2 * edge
        var filled = tuning
        filled.columns = columns
        filled.width = width
        filled.processingWidth = width
        return filled
    }

    public mutating func setIsland(_ island: HUDIsland?) {
        if self.island != island {
            self.island = island
            scope.tune(Self.fillIsland(tuning, island))
        }
    }

    public mutating func handle(_ event: DictationIndicatorEvent, now: Double, reduceMotion: Bool) {
        active = true
        switch event {
        case .reset:
            capturing = false
            jobs.removeAll()
            phase = .hidden
            completionPending = false
            loudness = DotScopeLevel.silent
            demoVoice = nil
        case let .configure(tuning):
            self.tuning = tuning
            scope.tune(Self.fillIsland(tuning, island))
        case .demoVoice:
            demoVoice = 0
        case .started:
            demoVoice = nil
            capturing = true
            phase = .recording
            phaseStarted = now
            completionPending = false
            loudness = DotScopeLevel.silent
            stage = .recording
            scope.restart(reduceMotion: reduceMotion)
        case let .meter(average, _):
            loudness = DotScopeLevel.loudness(rms: average)
        case let .submitted(job):
            capturing = false
            jobs.insert(job)
            showPipeline(now)
        case let .transcribing(job), let .processing(job):
            if jobs.contains(job) {
                showPipeline(now)
            }
        case .discarded:
            finishCapture(now, .hidden)
        case .cancelled:
            finishCapture(now, .cancelled)
        case let .jobCompleted(job):
            finishJob(job, now, .completed)
        case let .jobCancelled(job):
            finishJob(job, now, .cancelled)
        case let .jobFailed(job):
            finishJob(job, now, .failed)
        case .failed:
            finishCapture(now, .failed)
        }
    }

    mutating func finishCapture(_ now: Double, _ emptyPhase: DictationIndicatorPhase) {
        capturing = false
        if emptyPhase != .hidden {
            phaseStarted = now
        }
        completionPending = false
        if jobs.isEmpty {
            phase = emptyPhase
        } else {
            showPipeline(now)
        }
    }

    mutating func showPipeline(_ now: Double) {
        guard let next = DictationIndicatorPhase.active(capturing: capturing, pendingJobs: jobs.count) else { return }
        if next == .transcribing && phase != .transcribing {
            workingSince = now
        }
        phase = next
        if next == .recording {
            return
        }
        phaseStarted = now
        completionPending = false
    }

    mutating func finishJob(_ job: UInt64, _ now: Double, _ terminal: DictationIndicatorPhase) {
        guard jobs.remove(job) != nil else { return }
        if DictationIndicatorPhase.active(capturing: capturing, pendingJobs: jobs.count) != nil {
            showPipeline(now)
            return
        }
        if terminal == .completed {
            if phase != .transcribing {
                phase = .transcribing
                workingSince = now
            }
            completionPending = true
        } else {
            phase = terminal
            phaseStarted = now
            completionPending = false
        }
    }

    public mutating func step(now: Double, dt: Double, reduceMotion: Bool) -> DotFrame {
        let dt = dotClamp(Float(dt), 1.0 / 240.0, 1.0 / 20.0)
        if completionPending && now - workingSince >= Self.processingMinimum {
            phase = .completed
            phaseStarted = now
            completionPending = false
        }
        let elapsed = max(now - phaseStarted, 0)
        let terminalFinished = phase.visibleDuration.map { elapsed >= $0 } ?? false
        let visible = phase != .hidden && !terminalFinished
        if let stage = phase.stage {
            self.stage = stage
        }
        let loudness: Float
        if let time = demoVoice {
            let next = time + dt
            demoVoice = next
            loudness = DotScopeLevel.demoLoudness(next)
        } else {
            loudness = self.loudness
        }
        scope.advance(dt, DotScopeFrame(stage: stage, visible: visible, loudness: loudness, reduceMotion: reduceMotion))
        active = visible || !scope.settled
        return DotFrame(
            pose: scope.pose,
            tuning: scope.tuning,
            columns: scope.columns,
            rows: scope.rows,
            dots: scope.dots.map { value in
                SIMD2<UInt16>(
                    UInt16((dotClamp(value.x, 0, 1) * 65535).rounded(.toNearestOrAwayFromZero)),
                    UInt16((dotClamp(value.y, 0, 1) * 65535).rounded(.toNearestOrAwayFromZero))
                )
            }
        )
    }
}
