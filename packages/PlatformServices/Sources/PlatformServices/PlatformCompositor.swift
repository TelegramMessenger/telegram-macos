import Foundation

public protocol PlatformSurface: AnyObject {
    var frame: CGRect { get }
    var isShown: Bool { get }
    var shownOpacity: Float { get }
    var fillAlpha: CGFloat { get }
    var hasContents: Bool { get }
    var isMoving: Bool { get }
    var parentSurface: PlatformSurface? { get }
    var childSurfaces: [PlatformSurface] { get }
}

public protocol PlatformLayerTargets: AnyObject {
    func makeTarget(surface: AnyObject) -> PlatformLayerTarget?
    func makePlaceholder() -> PlatformLayerTarget?
}

public protocol PlatformLayerTarget: AnyObject {
    func makeRenderer(root: AnyObject) -> PlatformLayerRenderer
    func clear() -> Bool
    func enqueueCompletion(readback: Bool, _ completion: @escaping () -> Void) -> Bool
}

public protocol PlatformLayerRenderer: AnyObject {
    var nextFrameTime: TimeInterval { get }
    func target(_ target: PlatformLayerTarget)
    func place(_ root: AnyObject, in bounds: CGRect) -> Bool
    func begin() -> Bool
    func end(drawing bounds: CGRect?)
}

public protocol PlatformCompositor: AnyObject {
    var layerTargets: PlatformLayerTargets? { get }
    func begin(animated: Bool?)
    func afterAnimations(_ action: @escaping () -> Void)
    func commit()
    func flush()
    func openImplicit()
    func beforeCommit(_ body: @escaping () -> Void)
    func exclude(_ rects: [CGRect], from host: PlatformHost) -> Bool
    func setPaused(_ paused: Bool, for host: PlatformHost)
    func makeWidgetSurface(width: Int, height: Int, pixelFormat: UInt32) -> PlatformWidgetFrameSurface?
    func makeBGRASnapshotImage(data: Data, width: Int, height: Int, bytesPerRow: Int, size: CGSize) -> AnyObject?
}

public extension PlatformCompositor {
    var layerTargets: PlatformLayerTargets? { nil }
    func exclude(_ rects: [CGRect], from host: PlatformHost) -> Bool { rects.isEmpty }
    func setPaused(_ paused: Bool, for host: PlatformHost) {}
    func makeWidgetSurface(width: Int, height: Int, pixelFormat: UInt32) -> PlatformWidgetFrameSurface? { nil }
    func makeBGRASnapshotImage(data: Data, width: Int, height: Int, bytesPerRow: Int, size: CGSize) -> AnyObject? { nil }

    @discardableResult func batch<T>(animated: Bool? = nil, _ body: () throws -> T) rethrows -> T {
        begin(animated: animated)
        defer { commit() }
        return try body()
    }
}
