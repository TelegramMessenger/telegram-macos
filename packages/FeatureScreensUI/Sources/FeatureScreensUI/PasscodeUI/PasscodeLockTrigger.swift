import SwiftSignalKit

public final class PasscodeLockTrigger {
    private let promise = Promise<Bool>()
    private var idle: Signal<Bool, NoError> = .never()
    public init() {
    }
    public var signal: Signal<Bool, NoError> { self.promise.get() }
    public func installIdleTrigger(_ idle: Signal<Bool, NoError>) {
        self.idle = idle
        self.promise.set(idle)
    }
    public func trigger(_ lock: Signal<Bool, NoError>) { self.promise.set(lock |> then(self.idle)) }
}
