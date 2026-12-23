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
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var camera = PlatformPermissionStatus.undetermined
    private var activeRequest: DesktopFilePanel<PlatformPermissionStatus>?
    private var waiting: [(Bool) -> Void] = []

    public init(bus: PortalCameraBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.deliver = deliver
    }

    public func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus {
        switch device {
        case .audio: return .granted
        case .video: return lock.withLock { camera }
        }
    }

    public func request(_ device: PlatformCaptureDevice, completion: @escaping (_ granted: Bool) -> Void) {
        guard status(of: device) != .granted else { return deliver { completion(true) } }
        let started: DesktopFilePanel<PlatformPermissionStatus>? = lock.withLock {
            waiting.append(completion)
            guard activeRequest == nil else { return nil }
            let panel = DesktopFilePanel<PlatformPermissionStatus> { [self] _, outcome in
                if case let .chosen(status) = outcome {
                    finish(status)
                } else {
                    finish(.undetermined)
                }
            }
            activeRequest = panel
            return panel
        }
        guard let panel = started else { return }
        let token = PortalFileChooserRequest.makeToken()
        runPortalRequest(
            panel: panel,
            expectedHandle: PortalFileChooserRequest.handlePath(sender: bus.uniqueName, token: token),
            onResponse: bus.onResponse,
            onServiceLoss: bus.onServiceLoss,
            send: { bus.accessCamera(token: token, reply: $0) },
            mapResponse: { code in
                switch code {
                case 0: return .chosen(.granted)
                case 1: return .chosen(.denied)
                default: return .chosen(.undetermined)
                }
            },
            failure: .chosen(.undetermined)
        )
    }

    private func finish(_ status: PlatformPermissionStatus) {
        let completions: [(Bool) -> Void] = lock.withLock {
            defer { waiting = [] }
            camera = status
            activeRequest = nil
            return waiting
        }
        deliver { completions.forEach { $0(status == .granted) } }
    }
}
