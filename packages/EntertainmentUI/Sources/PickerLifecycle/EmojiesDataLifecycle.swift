import Foundation
import LoomCore

package final class EmojiesDataLifecycle {
    package typealias Schedule = (_ delay: Double, _ fire: @escaping () -> Void) -> () -> Void

    private struct Handlers {
        let release: () -> Void
        let rebuild: () -> Void
    }

    private let runtime: LoomRuntime
    private let schedule: Schedule
    private var cancelTimer: (() -> Void)?
    private var handlers: Handlers?
    private var afterRebuild: [() -> Void] = []

    package var isVisible: Bool { runtime.value(of: "visible") == .bool(true) }

    package init(document: Document, timeout: Double? = nil, schedule: @escaping Schedule = EmojiesDataLifecycle.onMainQueue) {
        self.runtime = LoomRuntime(document: document, initialState: timeout.map { ["timeout": .double($0)] } ?? [:], trust: .app)
        self.schedule = schedule
    }

    deinit {
        cancelTimer?()
    }

    package static func onMainQueue(_ delay: Double, _ fire: @escaping () -> Void) -> () -> Void {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.setEventHandler(handler: fire)
        timer.schedule(deadline: .now() + delay)
        timer.resume()
        return { timer.cancel() }
    }

    package func attach(release: @escaping () -> Void, rebuild: @escaping () -> Void) {
        handlers = Handlers(release: release, rebuild: rebuild)
    }

    package func visibility(_ event: String, onStage: @escaping (Bool) -> Void = { _ in }, beforeDisappearing: () -> Void = {}) {
        dispatch("visibility." + event, onStage: onStage, beforeDisappearing: beforeDisappearing)
    }

    package func willAppear() { dispatch("willAppear") }
    package func willDisappear() { dispatch("willDisappear") }
    package func hostWillAppear() { dispatch("hostWillAppear") }
    package func hostWillDisappear() { dispatch("hostWillDisappear") }
    package func prepare(onStage: @escaping (Bool) -> Void) { dispatch("prepare", onStage: onStage) }
    package func whenRebuilt(_ callback: @escaping () -> Void) { dispatch("whenRebuilt", callback: callback) }
    package func didApplyTransition() { dispatch("didApplyTransition") }
    package func invalidate() { dispatch("invalidate") }

    private func dispatch(_ event: String, onStage: @escaping (Bool) -> Void = { _ in }, beforeDisappearing: () -> Void = {},
                          callback: (() -> Void)? = nil, capturedHandlers: Handlers? = nil) {
        let handlers = capturedHandlers ?? self.handlers
        guard runtime.handle("step", [.string(event), .bool(handlers != nil)]),
              let effects = runtime.value(of: "effects")?.asList else { return }
        for effect in effects {
            switch effect.asString {
            case "stageOn": onStage(true)
            case "stageOff": onStage(false)
            case "beforeDisappearing": beforeDisappearing()
            case "cancelTimer":
                cancelTimer?()
                cancelTimer = nil
            case "scheduleTimer":
                cancelTimer?()
                cancelTimer = runtime.value(of: "timeout")?.asDouble.map { timeout in
                    schedule(timeout) { [weak self] in self?.dispatch("timerFired") }
                }
            case "beginRebuild": dispatch("beginRebuild", capturedHandlers: handlers)
            case "rebuild": handlers?.rebuild()
            case "release": handlers?.release()
            case "detach": self.handlers = nil
            case "queueCallback":
                if let callback { afterRebuild.append(callback) }
            case "invokeCallback": callback?()
            case "clearCallbacks": afterRebuild.removeAll()
            case "applyCallbacks":
                let pending = afterRebuild
                afterRebuild.removeAll()
                pending.forEach { $0() }
            case "afterPreparation":
                whenRebuilt { [weak self] in self?.dispatch("prepareFinished", onStage: onStage) }
            case let action? where action.hasPrefix("step."):
                dispatch(String(action.dropFirst("step.".count)), onStage: onStage, beforeDisappearing: beforeDisappearing)
            default: break
            }
        }
    }
}
