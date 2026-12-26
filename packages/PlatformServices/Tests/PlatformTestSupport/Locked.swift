import Foundation

public final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    public init(_ value: Value) { stored = value }

    public var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    public func change(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
    public func add<Element>(_ element: Element) where Value == [Element] { change { $0.append(element) } }
}
