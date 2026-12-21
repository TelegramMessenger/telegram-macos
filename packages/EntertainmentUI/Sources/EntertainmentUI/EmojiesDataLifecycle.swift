import Foundation
import InputDataUI
import LoomCore
import SwiftSignalKit

final class EmojiesDataLifecycle {
    private static let document: Document = {
        guard let document = try? LoomScreenSource.bundled(id: "entertainment.picker.data-lifecycle", bundle: .module).bundledDocument() else {
            preconditionFailure("Missing bundled picker data lifecycle")
        }
        return document
    }()

    private struct Handlers {
        let release: () -> Void
        let rebuild: () -> Void
    }

    private let runtime: LoomRuntime
    private let timer = MetaDisposable()
    private var handlers: Handlers?
    private var afterRebuild: [() -> Void] = []

    var isVisible: Bool { runtime.value(of: "visible") == .bool(true) }

    init(timeout: Double? = nil) {
        self.runtime = LoomRuntime(document: Self.document, initialState: timeout.map { ["timeout": .double($0)] } ?? [:], trust: .app)
    }

    deinit {
        timer.dispose()
    }

    static func whileOnStage<T>(_ onStage: Signal<Bool, NoError>, full: Signal<[T], NoError>, loading: PanelViewportPlanner.CatalogLoading, queue: Queue, needsFullAtOnce: @escaping () -> Bool) -> Signal<[T], NoError> {
        let featuredStage = Atomic(value: loading.featuredStage(active: false, warm: false, linked: false))
        return onStage |> mapToSignal { onStage -> Signal<[T], NoError> in
            let linked = needsFullAtOnce()
            let next = featuredStage.modify { loading.featuredStage(active: onStage, warm: $0.warm, linked: linked) }
            switch next.action {
            case .idle:
                return .never()
            case .placeholder:
                return .single([]) |> then(.complete() |> delay(loading.featuredDelay, queue: queue)) |> then(full)
            case .fetch:
                return full
            }
        }
    }

    static func installedBeforeFeatured<Installed, Featured>(_ installed: Signal<Installed, NoError>, featured: Signal<Featured, NoError>, emptyFeatured: Featured, onStage: Signal<Bool, NoError>) -> Signal<(Installed, Featured), NoError> {
        Signal { subscriber in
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
        handlers = Handlers(release: release, rebuild: rebuild)
    }

    func visibility(_ event: String, onStage: @escaping (Bool) -> Void = { _ in }, beforeDisappearing: () -> Void = {}) {
        dispatch("visibility." + event, onStage: onStage, beforeDisappearing: beforeDisappearing)
    }

    func willAppear() { dispatch("willAppear") }
    func willDisappear() { dispatch("willDisappear") }
    func hostWillAppear() { dispatch("hostWillAppear") }
    func hostWillDisappear() { dispatch("hostWillDisappear") }
    func prepare(onStage: @escaping (Bool) -> Void) { dispatch("prepare", onStage: onStage) }
    func whenRebuilt(_ callback: @escaping () -> Void) { dispatch("whenRebuilt", callback: callback) }
    func didApplyTransition() { dispatch("didApplyTransition") }
    func invalidate() { dispatch("invalidate") }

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
            case "cancelTimer": timer.set(nil)
            case "scheduleTimer":
                if let timeout = runtime.value(of: "timeout")?.asDouble {
                    let delaySignal = Signal<Void, NoError>.complete() |> delay(timeout, queue: Queue.mainQueue())
                    timer.set(delaySignal.start(completed: { [weak self] in self?.dispatch("timerFired") }))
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
