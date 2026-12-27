import Foundation
import Postbox
import SwiftSignalKit

public struct SlowMode: Equatable {
    public let validUntil: Int32?
    public let timeout: Int32?
    public let sendingIds: [MessageId]

    public init(validUntil: Int32? = nil, timeout: Int32? = nil, sendingIds: [MessageId] = []) {
        self.validUntil = validUntil
        self.timeout = timeout.flatMap { $0 > 0 ? $0 : nil }
        self.sendingIds = sendingIds
    }

    public func withUpdatedTimeout(_ timeout: Int32?) -> SlowMode {
        SlowMode(validUntil: validUntil, timeout: timeout, sendingIds: sendingIds)
    }

    public func timeLeft(afterSeconds elapsed: TimeInterval) -> Int32? {
        guard let timeout else { return nil }
        let left = Int64(timeout) - Int64(max(0, elapsed).rounded(.down))
        return left > 0 ? Int32(left) : nil
    }

    /// The seconds left, sent now and each time the server's second changes. Sends `nil` and completes when the wait is over.
    public func countdown(now: @escaping () -> TimeInterval,
                          wait: @escaping (TimeInterval) -> Signal<Void, NoError> = { .complete() |> delay($0, queue: .mainQueue()) }) -> Signal<Int32?, NoError> {
        guard let validUntil else { return .single(nil) }
        return Signal { subscriber in
            let next = MetaDisposable()
            func tick() {
                let left = TimeInterval(validUntil) - now(), seconds = left.rounded(.up)
                guard seconds > 0 else {
                    subscriber.putNext(nil)
                    return subscriber.putCompletion()
                }
                next.set(wait(left - seconds + 1).start(completed: tick))
                subscriber.putNext(Int32(seconds))
            }
            tick()
            return next
        }
    }

    public var hasLocked: Bool { timeout != nil || !sendingIds.isEmpty }

    public var errorText: String? {
        if let timeout { return slowModeTooltipText(timeout) }
        return sendingIds.isEmpty ? nil : L.slowMode.multipleError
    }
}
