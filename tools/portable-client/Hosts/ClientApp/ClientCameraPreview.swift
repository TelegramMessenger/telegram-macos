import Foundation
import PlatformServices

final class ClientCameraPreview {
    private let makeSession: (String) -> PlatformCameraSession?
    private var session: PlatformCameraSession?
    private var surface: ClientVideoSurface?
    private(set) var device: String?
    var failed: (PlatformCameraFailure) -> Void = { _ in }

    init(makeSession: @escaping (String) -> PlatformCameraSession?) {
        self.makeSession = makeSession
    }

    deinit { session?.stop() }

    func show(_ id: String?, retry: Bool = false) {
        guard id != device || (retry && session == nil) else { return }
        let previous = session
        (session, surface, device) = (nil, nil, id)
        previous?.stop()
        guard let id else { return }
        guard let camera = makeSession(id) else { return failed(.unavailable) }
        let target = ClientVideoSurface()
        (session, surface) = (camera, target)
        camera.start(preview: target) { [weak self, weak target] event in
            guard case let .failed(reason) = event else { return }
            DispatchQueue.main.async {
                guard let self, let target, self.surface === target else { return }
                (self.session, self.surface) = (nil, nil)
                self.failed(reason)
            }
        }
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard let device, name == "camera:\(device)", let surface else { return false }
        return surface.draw(canvas, rect, Radii(), fills: true)
    }
}
