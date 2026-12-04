import SwiftSignalKit

final class InviteJoinAction {
    private var closed = false
    private var nextId: UInt64 = 0
    private var pending: UInt64?

    func begin() -> UInt64? {
        guard !closed, pending == nil else { return nil }
        nextId &+= 1
        pending = nextId
        return nextId
    }

    func take(_ id: UInt64, terminal: Bool) -> Bool {
        guard !closed, pending == id else { return false }
        pending = nil
        if terminal { closed = true }
        return true
    }

    func detach(_ id: UInt64) -> ((Bool) -> Bool)? {
        guard take(id, terminal: true) else { return nil }
        let consumed = Atomic(value: false)
        return { _ in !consumed.swap(true) }
    }

    func close() {
        closed = true
        pending = nil
    }
}
