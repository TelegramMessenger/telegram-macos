import Foundation

package protocol WidgetSessionRole {
    associatedtype Kind: Equatable
    var kind: Kind { get }
    func close()
}

package final class WidgetSessionBinding<Role: WidgetSessionRole> {
    package enum Outcome {
        case bound(Role)
        case conflict
        case ended
    }

    private let lock = NSLock()
    private var role: Role?
    private var ended = false

    package init() {}

    package var current: Role? {
        lock.lock()
        defer { lock.unlock() }
        return role
    }

    package var isUnbound: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !ended && role == nil
    }

    package func bind(_ kind: Role.Kind, make: () -> Role?) -> Outcome {
        lock.lock()
        defer { lock.unlock() }
        guard !ended else { return .ended }
        if let role { return role.kind == kind ? .bound(role) : .conflict }
        guard let made = make() else { return .ended }
        role = made
        return .bound(made)
    }

    package func end() {
        lock.lock()
        let role = self.role
        self.role = nil
        ended = true
        lock.unlock()
        role?.close()
    }
}
