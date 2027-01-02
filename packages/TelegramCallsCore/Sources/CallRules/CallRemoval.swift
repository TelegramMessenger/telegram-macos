import TelegramCore

package func hangUpMakesCallRemovable(_ state: CallSessionState?, isOutgoing: Bool, hasCallContext: Bool) -> Bool {
    callRule(78, callSessionBytes(state) + [isOutgoing ? 1 : 0, hasCallContext ? 1 : 0]) == [1]
}

public func callSlot<T: AnyObject>(_ current: T?, removing owner: T) -> T? {
    return current === owner ? nil : current
}
