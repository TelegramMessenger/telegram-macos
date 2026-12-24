import SwiftSignalKit

package final class PasscodeVerification {
    private let queue: Queue
    private let disposable = MetaDisposable()
    private var cancelled = false
    package private(set) var isInProgress = false
    package init(queue: Queue = Queue(name: "PasscodeVerification", qos: .userInitiated)) { self.queue = queue }

    @discardableResult
    package func run<Result>(_ operation: @escaping () -> Result, completion: @escaping (Result) -> Void) -> Bool {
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
    package func cancel() {
        cancelled = true
        isInProgress = false
        disposable.set(nil)
    }
    deinit { disposable.dispose() }
}
