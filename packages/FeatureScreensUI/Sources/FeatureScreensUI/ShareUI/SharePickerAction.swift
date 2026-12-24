import InputDataUI
import AppAnalytics
import Dispatch
import SwiftSignalKit
import Foundation; import LoomCore; import LoomUI; import PlatformServices

enum SharePickerActionStart { case started, busy, closed, cancelled }

final class SharePickerAction {
    private let disposable = MetaDisposable()
    private var generation: UInt64 = 0
    private var pending: UInt64?
    private var closed = false
    func reset() {
        generation &+= 1
        pending = nil
        disposable.set(nil)
    }
    func close() {
        closed = true
        reset()
    }
    private func finish(_ generation: UInt64) -> Bool {
        guard !closed, pending == generation else { return false }
        pending = nil
        return true
    }
    private func interrupted(_ generation: UInt64) -> SharePickerActionStart? { closed ? .closed : (pending != generation ? .cancelled : nil) }

    @discardableResult
    func start<Value, Failure>(context: AnalyticsContext, request: () -> Signal<Value, Failure>, next: @escaping (Value) -> Void, error: @escaping (Failure) -> Void, completed: @escaping () -> Void) -> SharePickerActionStart {
        if closed { return .closed }
        if pending != nil { return .busy }
        generation &+= 1
        let generation = self.generation
        pending = generation
        let subscription = MetaDisposable()
        disposable.set(subscription)
        if let interrupted = interrupted(generation) { return interrupted }
        let signal = context.withPresentation(request)
        if let interrupted = interrupted(generation) { return interrupted }
        subscription.set(context.preservingPresentation(signal |> take(1) |> deliverOnMainQueue).start(
            next: { [weak self] in if self?.finish(generation) == true { next($0) } },
            error: { [weak self] in if self?.finish(generation) == true { error($0) } },
            completed: { [weak self] in if self?.finish(generation) == true { completed() } }
        ))
        return .started
    }
    deinit { disposable.dispose() }
}

func sharePickerConfirmation(context: AnalyticsContext, window: PlatformWindow, header: String, information: String, ok: String) -> Signal<Bool, NoError> {
    Signal { subscriber in
        let lifetime = context.beginPresentation()
        let deliver: (Bool?) -> Void = { value in
            context.withPresentation {
                if let value { subscriber.putNext(value) }
                subscriber.putCompletion()
            }
        }
        LoomAppUI.ask(information, title: header, ok: ok, for: window) { answer in
            guard answer.dismissed else { return withExtendedLifetime(lifetime) { deliver(answer.ok) } }
            DispatchQueue.main.async { withExtendedLifetime(lifetime) { deliver(nil) } }
        }
        return EmptyDisposable
    } |> take(1)
}
