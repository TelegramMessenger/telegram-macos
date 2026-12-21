import Foundation

final class RWLock {
    init() {
        pthread_rwlock_init(&lock, nil)
    }

    deinit {
        pthread_rwlock_destroy(&lock)
    }

    func read<T>(_ block: () -> T) -> T {
        pthread_rwlock_rdlock(&lock)
        defer { pthread_rwlock_unlock(&lock) }
        return block()
    }

    func readWrite<T>(_ block: () -> T) -> T {
        pthread_rwlock_wrlock(&lock)
        defer { pthread_rwlock_unlock(&lock) }
        return block()
    }

    private var lock = pthread_rwlock_t()
}

@propertyWrapper
struct RWLocked<T> {
    init(wrappedValue: T) {
        value = wrappedValue
    }

    var wrappedValue: T {
        get {
            lock.read {
                value
            }
        }
        set {
            lock.readWrite {
                value = newValue
            }
        }
    }

    private var value: T
    private let lock = RWLock()
}

