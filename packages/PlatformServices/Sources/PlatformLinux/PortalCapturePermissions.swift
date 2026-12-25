import Dispatch
import Foundation
import PlatformServices

public protocol PortalCameraBus: AnyObject {
    var uniqueName: String { get }
    func accessCamera(token: String, reply: @escaping (_ handle: String?) -> Void)
    func onResponse(handle: String, _ handler: @escaping (_ code: UInt32) -> Void) -> PlatformObservation
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class PortalCapturePermissions: PlatformCapturePermissions {
    private let bus: PortalCameraBus
    private let waiters: PlatformPermissionWaiters
    private let lock = NSLock()
    private var camera = PlatformPermissionStatus.undetermined
    private var activeRequest: DesktopFilePanel<PlatformPermissionStatus>?

    public init(bus: PortalCameraBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        waiters = PlatformPermissionWaiters(deliver: deliver)
    }

    public func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus {
        device == .audio ? .granted : lock.withLock { camera }
    }

    public func request(_ device: PlatformCaptureDevice, completion: @escaping (_ granted: Bool) -> Void) {
        guard status(of: device) != .granted else { return waiters.respond(true, to: completion) }
        guard waiters.enqueue(device, completion) else { return }
        let panel = DesktopFilePanel<PlatformPermissionStatus> { [self] _, outcome in
            let status: PlatformPermissionStatus = if case let .chosen(value) = outcome { value } else { .undetermined }
            waiters.finish(device, granted: status == .granted) { [self] in
                lock.withLock { (camera, activeRequest) = (status, nil) }
            }
        }
        lock.withLock { activeRequest = panel }
        let token = PortalFileChooserRequest.makeToken()
        runPortalRequest(
            panel: panel,
            expectedHandle: PortalFileChooserRequest.handlePath(sender: bus.uniqueName, token: token),
            onResponse: bus.onResponse,
            onServiceLoss: bus.onServiceLoss,
            send: { bus.accessCamera(token: token, reply: $0) },
            mapResponse: { $0 == 0 ? .chosen(.granted) : $0 == 1 ? .chosen(.denied) : .chosen(.undetermined) },
            failure: .chosen(.undetermined)
        )
    }
}
