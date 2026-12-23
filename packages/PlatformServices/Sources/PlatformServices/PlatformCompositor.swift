import Foundation

public protocol PlatformSurface: AnyObject {
    var isShown: Bool { get }
    var shownOpacity: Float { get }
    var fillAlpha: CGFloat { get }
    var hasContents: Bool { get }
    var isMoving: Bool { get }
    var parentSurface: PlatformSurface? { get }
    var childSurfaces: [PlatformSurface] { get }
}

public protocol PlatformCompositor: AnyObject {
    func begin(animated: Bool?)
    func afterAnimations(_ action: @escaping () -> Void)
    func commit()
    func flush()
    func openImplicit()
    func beforeCommit(_ body: @escaping () -> Void)
    func exclude(_ rects: [CGRect], from host: PlatformHost) -> Bool
    func setPaused(_ paused: Bool, for host: PlatformHost)
}

public extension PlatformCompositor {
    func exclude(_ rects: [CGRect], from host: PlatformHost) -> Bool { rects.isEmpty }
    func setPaused(_ paused: Bool, for host: PlatformHost) {}

    @discardableResult func batch<T>(animated: Bool? = nil, _ body: () throws -> T) rethrows -> T {
        begin(animated: animated)
        defer { commit() }
        return try body()
    }
}
