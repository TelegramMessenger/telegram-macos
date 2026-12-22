import Foundation
import LoomCore
import StoryStripInput

protocol StoryRevealScrollTarget: AnyObject {
    var revealOffset: CGFloat { get }
    var revealLimit: CGFloat { get }
    func revealScroll(to y: CGFloat)
}

protocol StoryRevealBody: StoryRevealScrollTarget {
    var hasStorySpace: Bool { get }
}

final class StoryRevealDriver {
    let model: StoryRevealModel
    weak var table: StoryRevealScrollTarget?
    private let frames: LoomFrameDriver
    private var cancelFrames: (() -> Void)?
    private let now: () -> Double

    var didChange: (_ previousFraction: CGFloat, _ tracking: Bool) -> Void = { _, _ in }

    init(table: StoryRevealScrollTarget?, model: StoryRevealModel = StoryRevealModel(), frames: LoomFrameDriver, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.table = table
        self.model = model
        self.frames = frames
        self.now = now
    }

    deinit {
        self.cancelFrames?()
    }

    private struct Snapshot: Equatable {
        var fraction: CGFloat
        var animating: Bool
        var tracking: Bool
    }

    private var snapshot: Snapshot {
        return Snapshot(fraction: self.model.fraction, animating: self.model.isAnimating, tracking: self.model.isTracking)
    }

    func handle(phase: StoryStripPhase, momentum: StoryStripPhase, deltaX: CGFloat, deltaY: CGFloat, precise: Bool, timestamp: Double) -> Bool {
        let time = StoryRevealDriver.eventTime(timestamp, now: self.now())
        return self.handle(StoryRevealInput(phase: StoryRevealInput.Phase(phase), momentum: StoryRevealInput.Momentum(momentum), deltaX: deltaX, deltaY: deltaY, precise: precise, time: time))
    }

    func handle(_ input: StoryRevealInput) -> Bool {
        guard let table = self.table else {
            return false
        }
        let previous = self.snapshot
        let decision = self.model.handle(input, tableOffset: table.revealOffset)
        self.sync(from: previous)
        return decision == .consumed
    }

    func tableDidScroll() {
        guard let table = self.table else {
            return
        }
        let previous = self.snapshot
        self.model.tableDidScroll(offset: table.revealOffset, time: self.now())
        self.sync(from: previous)
    }

    func finishIfPartial() {
        let previous = self.snapshot
        self.model.finishIfPartial(time: self.now())
        self.sync(from: previous)
    }

    func setRevealed(_ revealed: Bool, animated: Bool) {
        let previous = self.snapshot
        self.model.setRevealed(revealed, animated: animated, time: self.now())
        self.sync(from: previous)
    }

    func setEnabled(_ enabled: Bool) {
        guard self.model.enabled != enabled else {
            return
        }
        let previous = self.snapshot
        self.model.advance(to: self.now())
        self.model.enabled = enabled
        self.sync(from: previous)
    }

    #if DEBUG
    private(set) var ticks = 0
    #endif

    func tick() {
        #if DEBUG
        self.ticks += 1
        #endif
        let previous = self.snapshot
        self.model.advance(to: self.now())
        self.sync(from: previous)
    }

    private func sync(from previous: Snapshot) {
        if self.snapshot != previous {
            self.didChange(previous.fraction, self.model.isTracking)
        }
        if let delta = self.model.takeTableDelta() {
            self.scrollTable(by: delta)
        }
        if self.model.isAnimating {
            if self.cancelFrames == nil {
                self.cancelFrames = self.frames.loomFrames(maxFps: 0, { [weak self] _ in
                    self?.tick()
                })
            }
        } else if let cancelFrames = self.cancelFrames {
            self.cancelFrames = nil
            cancelFrames()
        }
    }

    private func scrollTable(by delta: CGFloat) {
        guard let table = self.table else {
            return
        }
        let limit = table.revealLimit
        let target = table.revealOffset + delta
        let y = min(max(0, target), limit)
        if abs(table.revealOffset - y) > 0.01 {
            table.revealScroll(to: y)
        }
        if target >= limit {
            self.model.stopGlide()
        }
    }

    static func eventTime(_ timestamp: Double, now: Double) -> Double {
        return abs(now - timestamp) < 0.5 ? min(timestamp, now) : now
    }
}

extension StoryRevealInput.Phase {
    init(_ phase: StoryStripPhase) {
        switch phase {
        case .began:
            self = .began
        case .changed:
            self = .changed
        case .stationary:
            self = .stationary
        case .ended:
            self = .ended
        case .cancelled:
            self = .cancelled
        case .mayBegin:
            self = .mayBegin
        case .none, .other:
            self = .none
        }
    }
}

extension StoryRevealInput.Momentum {
    init(_ phase: StoryStripPhase) {
        switch phase {
        case .began:
            self = .began
        case .changed, .stationary:
            self = .changed
        case .ended, .cancelled:
            self = .ended
        case .none, .mayBegin, .other:
            self = .none
        }
    }
}
