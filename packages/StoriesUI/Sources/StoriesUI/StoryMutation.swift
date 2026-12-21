import Foundation
import SwiftSignalKit

final class StoryMutation {
    private let request = MetaDisposable()
    private var operation: UUID?
    private(set) var acceptsRequests = true

    var canStart: Bool { acceptsRequests && operation == nil }

    func isCurrent(_ operation: UUID) -> Bool {
        acceptsRequests && self.operation == operation
    }

    func resume() {
        acceptsRequests = true
    }

    func suspend(beforeCancellation: () -> Void = {}) {
        acceptsRequests = false
        operation = nil
        beforeCancellation()
        request.set(nil)
    }

    func run<E>(_ signal: @autoclosure () -> Signal<Never, E>, pending: @escaping (Bool) -> Void, failed: @escaping () -> Void, completed: @escaping (UUID) -> Void) {
        run(signal(), progress: { Self.tracking($0, pending: pending) }, failed: failed, completed: completed)
    }

    func run<E>(_ signal: @autoclosure () -> Signal<Never, E>, progress: (Signal<Never, E>) -> Signal<Never, E>,
                failed: @escaping () -> Void, completed: @escaping (UUID) -> Void) {
        runRequest(signal(), progress: progress, next: { _ in }, failed: failed, completed: completed)
    }

    static func tracking<T, E>(_ signal: Signal<T, E>, pending: @escaping (Bool) -> Void) -> Signal<T, E> {
        pending(true)
        return signal |> afterDisposed { pending(false) }
    }

    func runValues<Value>(_ signal: Signal<Value, NoError>, pending: @escaping (Bool) -> Void, next: @escaping (Value) -> Void) {
        runRequest(signal, progress: { Self.tracking($0, pending: pending) }, next: next, failed: {}, completed: { _ in })
    }

    func tracked<Value, E>(_ signal: Signal<Value, E>) -> Signal<Value, E>? {
        guard canStart else { return nil }
        let operation = UUID()
        self.operation = operation
        return signal |> deliverOnMainQueue |> afterDisposed { [weak self] in
            if self?.operation == operation { self?.operation = nil }
        }
    }

    func runRequest<Value, E>(_ signal: @autoclosure () -> Signal<Value, E>, progress: (Signal<Value, E>) -> Signal<Value, E>,
                                    next: @escaping (Value) -> Void, failed: @escaping () -> Void, completed: @escaping (UUID) -> Void) {
        guard canStart else { return }
        let operation = UUID()
        self.operation = operation
        let disposable = MetaDisposable()
        request.set(disposable)
        let delivered = signal() |> deliverOnMainQueue |> afterDisposed { [weak self] in
            if self?.operation == operation { self?.operation = nil }
        }
        disposable.set(progress(delivered).start(next: { [weak self] value in
            if self?.isCurrent(operation) == true { next(value) }
        }, error: { [weak self] _ in
            if self?.isCurrent(operation) == true { failed() }
        }, completed: { [weak self] in
            if self?.isCurrent(operation) == true { completed(operation) }
        }))
    }

    func dispose() {
        request.dispose()
    }
}
