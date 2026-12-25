import Foundation

public extension Platform {
    static var makeCameraSurface: (() -> PlatformVideoSurface)?
}

public final class PortableCameraPreview: PlatformCameraPreview, PlatformSharePreview {
    public let layer: AnyObject
    public var content: AnyObject { layer }
    private let surface: PlatformVideoSurface
    private let session: PlatformCameraSession

    public init(layer: AnyObject, surface: PlatformVideoSurface, session: PlatformCameraSession) {
        (self.layer, self.surface, self.session) = (layer, surface, session)
    }

    deinit { session.stop() }

    public func setRunning(_ running: Bool) {
        if running {
            session.start(preview: surface) { _ in }
        } else {
            session.stop()
        }
    }
}

public extension PlatformCaptureDevices {
    func cameraPreview(uniqueID: String, mirrored: Bool?, fills: Bool) -> PlatformCameraPreview? {
        guard cameras(includingMuxed: true).contains(where: { $0.uniqueID == uniqueID }), let surface = Platform.makeCameraSurface?(),
              let session = Platform.current.makeCameraSession(uniqueID: uniqueID) else { return nil }
        surface.setAspectFill(fills)
        return PortableCameraPreview(layer: surface, surface: mirrored ?? true ? MirroredVideoSurface(surface) : surface, session: session)
    }

    func afterCameraPreviewChanges(_ action: @escaping () -> Void) { DispatchQueue.main.async(execute: action) }
}

final class MirroredVideoSurface: PlatformVideoSurface {
    private let surface: PlatformVideoSurface

    init(_ surface: PlatformVideoSurface) { self.surface = surface }

    func show(_ frame: PlatformVideoFrame) { frame.mirrored.map(surface.show) }
    func clear() { surface.clear() }
}
