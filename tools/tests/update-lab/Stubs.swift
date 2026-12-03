import Foundation

final class Atomic<T> {
    private var value: T
    private let lock = NSRecursiveLock()

    init(value: T) {
        self.value = value
    }

    func with<R>(_ f: (T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return f(value)
    }

    func modify(_ f: (T) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        value = f(value)
        return value
    }

    func swap(_ newValue: T) -> T {
        lock.lock()
        defer { lock.unlock() }
        let previous = value
        value = newValue
        return previous
    }
}

enum NoError: Error {}

protocol Disposable {
    func dispose()
}

final class ActionDisposable: Disposable {
    private let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    func dispose() {
        action()
    }
}

final class MetaDisposable {
    private var disposable: Disposable?

    func set(_ disposable: Disposable?) {
        self.disposable?.dispose()
        self.disposable = disposable
    }

    func dispose() {
        set(nil)
    }
}

final class Signal<T, E: Error> {
    private let subscribe: (@escaping (T) -> Void) -> Disposable

    init(_ subscribe: @escaping (@escaping (T) -> Void) -> Disposable) {
        self.subscribe = subscribe
    }

    func start(next: @escaping (T) -> Void) -> Disposable {
        return subscribe(next)
    }
}

final class ValuePromise<T: Equatable> {
    private var value: T
    private let ignoreRepeated: Bool
    private var subscribers: [(key: Int, next: (T) -> Void)] = []
    private var nextKey = 0

    init(_ value: T, ignoreRepeated: Bool) {
        self.value = value
        self.ignoreRepeated = ignoreRepeated
    }

    func set(_ newValue: T) {
        if self.ignoreRepeated && newValue == self.value {
            return
        }
        self.value = newValue
        for subscriber in self.subscribers {
            subscriber.next(newValue)
        }
    }

    func get() -> Signal<T, NoError> {
        return Signal { next in
            let key = self.nextKey
            self.nextKey += 1
            self.subscribers.append((key: key, next: next))
            next(self.value)
            return ActionDisposable {
                self.subscribers.removeAll { $0.key == key }
            }
        }
    }
}

final class Queue {
    private let queue: DispatchQueue

    init(_ queue: DispatchQueue) {
        self.queue = queue
    }

    static func mainQueue() -> Queue {
        return Queue(.main)
    }

    func async(_ f: @escaping () -> Void) {
        queue.async(execute: f)
    }
}

let resourcesQueue = Queue(DispatchQueue(label: "harness.resources"))

struct HarnessStrings {
    let unknownError = "An error occurred"
    let appUpdateErrorFailedDownload = "Download failed"
    let appUpdateErrorWrongInternal = "Invalid channel link"
    let appUpdateErrorNoInternal = "No channel link"
    let appUpdateErrorFailedUpdating = "Feed failed"
}

func strings() -> HarnessStrings {
    return HarnessStrings()
}

enum UpdaterSource: Equatable {
    case external
}

var updaterSource: UpdaterSource? = nil

func alternateUpdaterSource(_ source: UpdaterSource) -> UpdaterSource? {
    return nil
}

func applyPendingUpdaterSource() {
}

func trySwitchUpdaterBetweenSources() {
}
