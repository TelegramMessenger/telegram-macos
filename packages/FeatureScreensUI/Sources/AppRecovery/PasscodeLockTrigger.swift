import Foundation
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

public struct PasscodeAbsence {
    public typealias Moment = (idle: TimeInterval, awake: TimeInterval, withSleep: TimeInterval)

    private var last: Moment, away: TimeInterval

    public init(_ now: Moment) {
        last = now
        away = now.idle
    }

    public mutating func isOver(_ timeout: Int32, at now: Moment) -> Bool {
        guard !isLonger(than: timeout) else { return true }
        let awake = now.awake - last.awake, slept = now.withSleep - last.withSleep - awake
        let isUntouched = now.idle + 1 >= last.idle + awake
        if isUntouched {
            away += awake
        }
        away = max(now.idle, isUntouched || slept >= 1 ? away + slept : 0)
        last = now
        if isLonger(than: timeout) {
            return true
        }
        if !isUntouched {
            away = now.idle
        }
        return false
    }

    private func isLonger(than timeout: Int32) -> Bool {
        Int64(timeout) < Int64(away)
    }
}
