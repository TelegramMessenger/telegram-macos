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

    deinit { link?.invalidate() }

    private struct Snapshot: Equatable {
        var fraction: CGFloat
        var animating: Bool
        var tracking: Bool
    }

    private var snapshot: Snapshot {
        return Snapshot(fraction: self.model.fraction, animating: self.model.isAnimating, tracking: self.model.isTracking)
    }

    private func update<T>(_ change: () -> T) -> T {
        let previous = snapshot
        defer { sync(from: previous) }
        return change()
    }

    package func handle(_ input: StoryRevealInput) -> Bool {
        guard let table else { return false }
        return update { model.handle(input, tableOffset: table.revealOffset) == .consumed }
    }

    package func tableDidScroll(to offset: CGFloat) {
        guard model.fraction > 0, model.spring?.target != 0, table != nil else { return }
        update { model.tableDidScroll(offset: offset, time: now()) }
    }

    package func finishIfPartial() {
        update { model.finishIfPartial(time: now()) }
    }

    package func setRevealed(_ revealed: Bool, animated: Bool) {
        update { model.setRevealed(revealed, animated: animated, time: now()) }
    }

    package func setEnabled(_ enabled: Bool) {
        guard model.enabled != enabled else { return }
        update {
            model.advance(to: now())
            model.enabled = enabled
        }
    }

    func tick() {
        update { model.advance(to: now()) }
    }

    private func sync(from previous: Snapshot) {
        if snapshot != previous { didChange(previous.fraction, model.isTracking) }
        if let delta = model.takeTableDelta() { scrollTable(by: delta) }
        if model.isAnimating {
            link = link ?? LoomScreenFrames.shared.link(maxFps: 0) { [weak self] _ in self?.tick() }
        } else if let link {
            link.invalidate()
            self.link = nil
        }
    }

    private func scrollTable(by delta: CGFloat) {
        guard let table else { return }
        let limit = table.revealLimit, offset = table.revealOffset
        let target = offset + delta
        let y = min(max(0, target), limit)
        if abs(offset - y) > 0.01 { table.revealScroll(to: y) }
        if target >= limit { model.stopGlide() }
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
