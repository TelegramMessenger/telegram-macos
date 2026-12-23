import Foundation

public protocol PlatformCompositor: AnyObject {
    func begin(animated: Bool?)
    func afterAnimations(_ action: @escaping () -> Void)
    func commit()
    func flush()
    func openImplicit()
    func beforeCommit(_ body: @escaping () -> Void)
}

public extension PlatformCompositor {
    @discardableResult func batch<T>(animated: Bool? = nil, _ body: () throws -> T) rethrows -> T {
        begin(animated: animated)
        defer { commit() }
        return try body()
    }
}
