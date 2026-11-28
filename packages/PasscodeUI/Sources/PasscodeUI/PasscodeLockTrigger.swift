import Foundation
import SwiftSignalKit

public func passcodeLockIsActive(unlockedByWindow: [Bool], loggedOut: Bool) -> Bool {
    if loggedOut || unlockedByWindow.isEmpty {
        return false
    }
    return !unlockedByWindow.contains(true)
}

public final class PasscodeLockDeferral {
    private var isLocked: Bool = false
    private var pendingAction: (() -> Void)?

    public init() {
    }

    public func deferWhileLocked(_ action: @escaping () -> Void) -> Bool {
        guard self.isLocked else {
            return false
        }
        self.pendingAction = action
        return true
    }

    public func updateLocked(_ isLocked: Bool) {
        self.isLocked = isLocked
        if !isLocked, let action = self.pendingAction {
            self.pendingAction = nil
            action()
        }
    }

    public func discardPendingAction() {
        self.pendingAction = nil
    }
}

public final class PasscodeLockTrigger {
    private let promise = Promise<Bool>()
    private var idle: Signal<Bool, NoError> = .never()

    public init() {
    }

    public var signal: Signal<Bool, NoError> {
        return self.promise.get()
    }

    public func installIdleTrigger(_ idle: Signal<Bool, NoError>) {
        self.idle = idle
        self.promise.set(idle)
    }

    public func trigger(_ lock: Signal<Bool, NoError>) {
        self.promise.set(lock |> then(self.idle))
    }
}
