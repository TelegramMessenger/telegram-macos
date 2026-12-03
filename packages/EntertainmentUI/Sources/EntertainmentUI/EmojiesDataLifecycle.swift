import Foundation
import SwiftSignalKit

final class EmojiesDataLifecycle {
    static let releaseTimeout: Double = 5 * 60
    static let trimTimeout: Double = 60

    typealias Schedule = (Double, @escaping () -> Void) -> Disposable

    static let mainQueueSchedule: Schedule = { timeout, fire in
        return (Signal<Void, NoError>.complete() |> delay(timeout, queue: Queue.mainQueue())).start(completed: fire)
    }

    private struct Handlers {
        let release: () -> Void
        let rebuild: () -> Void
    }

    private let timeout: Double
    private let trimTimeout: Double
    private let schedule: Schedule
    private let now: () -> Double
    private var armedDeadline: Double?
    private var deadlineOverride: Double?
    private let timer = MetaDisposable()
    private let trimTimer = MetaDisposable()
    private var handlers: Handlers?
    private var trimOnStage: ((Bool) -> Void)?
    private var canTrim: () -> Bool = { true }

    private var afterRebuild: [() -> Void]?

    private(set) var isVisible: Bool = false
    private(set) var isHostVisible: Bool = false
    private(set) var isReleased: Bool = false
    private(set) var isArmed: Bool = false
    private(set) var isTrimArmed: Bool = false
    private(set) var isTrimming: Bool = false
    private(set) var needsTrim: Bool = false

    var isRebuilding: Bool {
        return self.afterRebuild != nil
    }

    init(timeout: Double = EmojiesDataLifecycle.releaseTimeout, trimTimeout: Double = EmojiesDataLifecycle.trimTimeout, schedule: @escaping Schedule = EmojiesDataLifecycle.mainQueueSchedule, now: @escaping () -> Double = { CFAbsoluteTimeGetCurrent() }) {
        self.timeout = timeout
        self.trimTimeout = trimTimeout
        self.schedule = schedule
        self.now = now
    }

    deinit {
        timer.dispose()
        trimTimer.dispose()
    }

    static func whileOnStage<T>(_ onStage: Signal<Bool, NoError>, full: Signal<[T], NoError>, fullDelay: Double, queue: Queue, needsFullAtOnce: @escaping () -> Bool = { false }) -> Signal<[T], NoError> {
        let didLoadFull = Atomic<Bool>(value: false)
        return onStage |> mapToSignal { onStage -> Signal<[T], NoError> in
            if !onStage {
                return .never()
            }
            if didLoadFull.swap(true) || needsFullAtOnce() {
                return full
            }
            return .single([]) |> then(.complete() |> delay(fullDelay, queue: queue)) |> then(full)
        }
    }

    static func installedBeforeFeatured<Installed, Featured>(_ installed: Signal<Installed, NoError>, featured: Signal<Featured, NoError>, emptyFeatured: Featured, onStage: Signal<Bool, NoError>) -> Signal<(Installed, Featured), NoError> {
        return Signal { subscriber in
            let installedReady = ValuePromise(false, ignoreRepeated: true)
            let featuredAfterInstalled = onStage |> mapToSignal { active -> Signal<Featured, NoError> in
                guard active else { return .never() }
                return installedReady.get() |> filter { $0 } |> take(1) |> mapToSignal { _ in featured }
            }
            let ordered = combineLatest(
                installed |> afterNext { _ in installedReady.set(true) },
                .single(emptyFeatured) |> then(featuredAfterInstalled)
            )
            return ordered.start(next: subscriber.putNext, completed: subscriber.putCompletion)
        }
    }

    func attach(release: @escaping () -> Void, rebuild: @escaping () -> Void) {
        self.handlers = Handlers(release: release, rebuild: rebuild)
    }

    func trimsShownData(onStage: @escaping (Bool) -> Void, canTrim: @escaping () -> Bool = { true }) {
        self.trimOnStage = onStage
        self.canTrim = canTrim
    }

    func didShowFullData() {
        guard self.trimOnStage != nil, !self.isReleased else {
            return
        }
        self.needsTrim = true
    }

    func willAppear() {
        self.isVisible = true
        self.deadlineOverride = nil
        self.cancel()
        self.cancelTrim()
        if self.isReleased, let handlers = self.handlers {
            self.rebuild(handlers)
        }
    }

    func willDisappear() {
        self.isVisible = false
        guard self.handlers != nil, !self.isReleased else {
            return
        }
        self.arm()
        self.armTrim()
    }

    func hostWillAppear() {
        self.isHostVisible = true
        self.deadlineOverride = nil
        self.cancel()
        self.cancelTrim()
    }

    func hostWillDisappear() {
        self.isHostVisible = false
        guard self.handlers != nil, !self.isVisible, !self.isReleased else {
            return
        }
        self.arm()
        self.armTrim()
    }

    func prepare(onStage: @escaping (Bool) -> Void) {
        guard self.isReleased, !self.isVisible, let handlers = self.handlers else {
            return
        }
        onStage(true)
        self.rebuild(handlers)
        self.arm()
        self.whenRebuilt { [weak self] in
            guard let self, !self.isVisible, !self.isReleased else {
                return
            }
            onStage(false)
            self.arm()
        }
    }

    func whenRebuilt(_ f: @escaping () -> Void) {
        if self.afterRebuild != nil {
            self.afterRebuild?.append(f)
        } else {
            f()
        }
    }

    func didApplyTransition() {
        guard let pending = self.afterRebuild else {
            return
        }
        self.afterRebuild = nil
        for f in pending {
            f()
        }
    }

    func releaseNow() {
        self.cancel()
        self.fire()
    }

    func invalidate() {
        self.cancel()
        self.cancelTrim()
        self.handlers = nil
        self.trimOnStage = nil
        self.canTrim = { true }
        self.afterRebuild = nil
    }

    private func rebuild(_ handlers: Handlers) {
        self.isReleased = false
        self.needsTrim = false
        if self.afterRebuild == nil {
            self.afterRebuild = []
        }
        handlers.rebuild()
    }

    private func arm() {
        guard !self.isHostVisible else {
            self.cancel()
            return
        }
        let now = self.now()
        let delay = self.deadlineOverride.map { max(0, $0 - now) } ?? self.timeout
        self.armedDeadline = now + delay
        self.isArmed = true
        self.timer.set(self.schedule(delay, { [weak self] in
            self?.fire()
        }))
    }

    private func cancel() {
        self.isArmed = false
        self.armedDeadline = nil
        self.timer.set(nil)
    }

    private func armTrim() {
        guard self.needsTrim, self.trimOnStage != nil, !self.isVisible, !self.isHostVisible, !self.isReleased else {
            return
        }
        self.isTrimArmed = true
        self.trimTimer.set(self.schedule(self.trimTimeout, { [weak self] in
            self?.trim()
        }))
    }

    private func cancelTrim() {
        self.isTrimArmed = false
        self.trimTimer.set(nil)
    }

    private func trim() {
        self.cancelTrim()
        guard self.needsTrim, let onStage = self.trimOnStage, !self.isVisible, !self.isHostVisible, !self.isReleased, self.handlers != nil else {
            return
        }
        guard self.canTrim() else {
            return
        }
        let deadline = self.armedDeadline
        self.cancel()
        self.isTrimming = true
        self.fire()
        self.isTrimming = false
        self.deadlineOverride = deadline
        self.prepare(onStage: onStage)
    }

    private func fire() {
        self.isArmed = false
        self.armedDeadline = nil
        self.deadlineOverride = nil
        self.cancelTrim()
        guard !self.isVisible, !self.isHostVisible, !self.isReleased, let handlers = self.handlers else {
            return
        }
        self.isReleased = true
        self.needsTrim = false
        self.afterRebuild = nil
        handlers.release()
    }
}
