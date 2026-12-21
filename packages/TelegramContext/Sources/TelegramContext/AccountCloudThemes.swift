import Foundation
import SwiftSignalKit
import TelegramCore

public final class AccountCloudThemes {
    private typealias Observer = Subscriber<[TelegramTheme], NoError>

    private final class State {
        private let lock = NSLock()
        var sourceID: Int? = 0
        var revision = 0
        var lastDelivered = 0
        var current: [TelegramTheme]?
        var observers: Bag<Observer>?

        func withLock<T>(_ body: (State) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(self)
        }

        func subscribe(_ subscriber: Observer) -> Disposable {
            let (current, index) = withLock { state in
                if state.observers == nil, state.sourceID != nil {
                    state.observers = Bag()
                }
                return (state.current, state.observers?.add(subscriber))
            }
            if let current {
                subscriber.putNext(current)
            }
            guard let index else { return EmptyDisposable }
            return ActionDisposable { [weak self] in
                self?.withLock { state in
                    state.observers?.remove(index)
                }
            }
        }

        func acceptDelivery(_ revision: Int) -> Bool {
            withLock { state in
                guard state.sourceID != nil, revision >= state.lastDelivered else { return false }
                state.lastDelivered = revision
                return true
            }
        }
    }

    private let state = State()
    private var subscription: Disposable?

    public init() {}

    deinit {
        subscription?.dispose()
    }

    public func observe(_ updates: Signal<[TelegramTheme], NoError>) {
        let sourceID = state.withLock { state -> Int? in
            guard let current = state.sourceID else { return nil }
            state.sourceID = current + 1
            return state.sourceID
        }
        guard let sourceID else { return }
        let next = updates.start(next: { [weak self] themes in
            self?.update(themes, sourceID: sourceID)
        })
        let previous = state.withLock { state -> Disposable? in
            guard state.sourceID == sourceID else { return next }
            let previous = subscription
            subscription = next
            return previous
        }
        previous?.dispose()
    }

    public func clear() {
        let (stopped, callbacks) = state.withLock { state in
            let stopped = subscription
            subscription = nil
            state.sourceID = nil
            state.current = []
            let callbacks = state.observers?.copyItems() ?? []
            state.observers = nil
            return (stopped, callbacks)
        }
        stopped?.dispose()
        guard !callbacks.isEmpty else { return }
        Queue.mainQueue().async {
            for observer in callbacks {
                observer.putNext([])
            }
        }
    }

    private func update(_ themes: [TelegramTheme], sourceID: Int) {
        let delivery = state.withLock { state -> ([Observer], Int)? in
            guard state.sourceID == sourceID else { return nil }
            guard let observers = state.observers, !observers.isEmpty else {
                state.current = themes
                return nil
            }
            guard state.current != themes else { return nil }
            state.current = themes
            state.revision += 1
            return (observers.copyItems(), state.revision)
        }
        guard let (callbacks, revision) = delivery else { return }
        Queue.mainQueue().async { [state] in
            for observer in callbacks {
                guard state.acceptDelivery(revision) else { return }
                observer.putNext(themes)
            }
        }
    }

    public func get() -> Signal<[TelegramTheme], NoError> {
        Signal { [state] subscriber in
            if Queue.mainQueue().isCurrent() {
                return state.subscribe(subscriber)
            }
            let registration = MetaDisposable()
            let pending = Atomic<Observer?>(value: subscriber)
            registration.set(ActionDisposable { _ = pending.swap(nil) })
            Queue.mainQueue().async {
                if let reader = pending.swap(nil) {
                    registration.set(state.subscribe(reader))
                }
            }
            return registration
        }
    }
}
