import PlatformServices; import Foundation
import LoomUI

package protocol StoryRevealScrollTarget: AnyObject {
    var revealOffset: CGFloat { get }
    var revealLimit: CGFloat { get }
    func revealScroll(to y: CGFloat)
}

package protocol StoryRevealBody: StoryRevealScrollTarget {
    var hasStorySpace: Bool { get }
}

package final class StoryRevealDriver {
    package let model: StoryRevealModel
    package weak var table: StoryRevealScrollTarget?
    private var link: LoomFrameLink?
    private let now: () -> Double

    package var didChange: (_ previousFraction: CGFloat, _ tracking: Bool) -> Void = { _, _ in }

    package init(table: StoryRevealScrollTarget?, model: StoryRevealModel = StoryRevealModel(), now: @escaping () -> Double = { PlatformClock.now }) {
        self.table = table
        self.model = model
        self.now = now
    }

    deinit {
        self.link?.invalidate()
    }

    private struct Snapshot: Equatable {
        var fraction: CGFloat
        var animating: Bool
        var tracking: Bool
    }

    private var snapshot: Snapshot {
        return Snapshot(fraction: self.model.fraction, animating: self.model.isAnimating, tracking: self.model.isTracking)
    }

    package func handle(_ input: StoryRevealInput) -> Bool {
        guard let table = self.table else {
            return false
        }
        let previous = self.snapshot
        let decision = self.model.handle(input, tableOffset: table.revealOffset)
        self.sync(from: previous)
        return decision == .consumed
    }

    package func tableDidScroll() {
        guard let table = self.table else {
            return
        }
        let previous = self.snapshot
        self.model.tableDidScroll(offset: table.revealOffset, time: self.now())
        self.sync(from: previous)
    }

    package func finishIfPartial() {
        let previous = self.snapshot
        self.model.finishIfPartial(time: self.now())
        self.sync(from: previous)
    }

    package func setRevealed(_ revealed: Bool, animated: Bool) {
        let previous = self.snapshot
        self.model.setRevealed(revealed, animated: animated, time: self.now())
        self.sync(from: previous)
    }

    package func setEnabled(_ enabled: Bool) {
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
            if self.link == nil {
                self.link = LoomScreenFrames.shared.link(maxFps: 0, { [weak self] _ in
                    self?.tick()
                })
            }
        } else if let link = self.link {
            link.invalidate()
            self.link = nil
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

    package static func eventTime(_ event: PlatformInputEvent, now: Double) -> Double {
        return abs(now - event.timestamp) < 0.5 ? min(event.timestamp, now) : now
    }
}

extension StoryRevealModel {
    package static func input(_ event: PlatformInputEvent, time: Double) -> StoryRevealInput {
        let phases: [PlatformScrollPhase: StoryRevealInput.Phase] = [.began: .began, .active: .changed, .ended: .ended, .cancelled: .cancelled, .mayBegin: .mayBegin]
        let glides: [PlatformScrollPhase: StoryRevealInput.Momentum] = [.began: .began, .active: .changed, .ended: .ended, .cancelled: .ended]
        let phase = phases[event.scrollPhase] ?? .none, momentum = glides[event.momentumScrollPhase] ?? .none
        return StoryRevealInput(phase: phase, momentum: momentum, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas, time: time)
    }
}
