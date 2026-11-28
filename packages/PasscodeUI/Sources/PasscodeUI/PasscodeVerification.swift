import BuildConfig
import SwiftSignalKit

final class PasscodeVerification {
    private let queue: Queue
    private let disposable = MetaDisposable()
    private var cancelled = false
    private(set) var isInProgress = false

    init(queue: Queue = Queue(name: "PasscodeVerification", qos: .userInitiated)) {
        self.queue = queue
    }

    @discardableResult
    func start(_ operation: @escaping () -> AppEncryptionStatus, completion: @escaping (AppEncryptionStatus) -> Void) -> Bool {
        return run(operation, completion: completion)
    }

    @discardableResult
    func run<Result>(_ operation: @escaping () -> Result, completion: @escaping (Result) -> Void) -> Bool {
        guard !cancelled, !isInProgress else { return false }
        isInProgress = true
        let check = Signal<Result, NoError> { subscriber in
            subscriber.putNext(operation())
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(queue) |> deliverOnMainQueue
        disposable.set(check.start(next: { [weak self] status in
            guard let self, !self.cancelled else { return }
            self.isInProgress = false
            completion(status)
        }))
        return true
    }

    func cancel() {
        cancelled = true
        isInProgress = false
        disposable.set(nil)
    }

    deinit {
        disposable.dispose()
    }
}
