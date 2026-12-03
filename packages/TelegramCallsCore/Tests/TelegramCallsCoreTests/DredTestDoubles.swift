import Foundation
import SwiftSignalKit

final class ManualFetch {
    private(set) var calls = 0
    private(set) var disposed = 0
    private let pipe = ValuePipe<Data?>()

    func signal() -> Signal<Data?, NoError> {
        self.calls += 1
        let signal = self.pipe.signal()
        return Signal { subscriber in
            let disposable = signal.start(next: { value in
                subscriber.putNext(value)
                subscriber.putCompletion()
            })
            return ActionDisposable { [weak self] in
                disposable.dispose()
                self?.disposed += 1
            }
        }
    }

    func deliver(_ data: Data?) {
        self.pipe.putNext(data)
    }
}

final class Deadline {
    private let pipe = ValuePipe<Void>()

    var signal: Signal<Void, NoError> {
        return self.pipe.signal()
    }

    func fire() {
        self.pipe.putNext(Void())
    }
}
