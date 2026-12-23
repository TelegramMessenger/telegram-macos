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
    private var request: PortalCameraRequest?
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
        let started: PortalCameraRequest? = lock.withLock {
            waiting.append(completion)
            guard request == nil else { return nil }
            request = PortalCameraRequest(bus: bus) { [self] in finish($0) }
            return request
        }
        started?.start()
    }

    private func finish(_ status: PlatformPermissionStatus) {
        let completions: [(Bool) -> Void] = lock.withLock {
            defer { waiting = [] }
            camera = status
            request = nil
            return waiting
        }
        deliver { completions.forEach { $0(status == .granted) } }
    }
}

private final class PortalCameraRequest {
    private let bus: PortalCameraBus
    private let lock = NSLock()
    private var completion: ((PlatformPermissionStatus) -> Void)?
    private var serviceLoss: PlatformObservation?
    private var response: (handle: String, observation: PlatformObservation)?

    init(bus: PortalCameraBus, completion: @escaping (PlatformPermissionStatus) -> Void) {
        self.bus = bus
        self.completion = completion
    }

    func start() {
        let token = "tg" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let loss = bus.onServiceLoss { [weak self] in self?.finish(.undetermined) }
        let isOpen: Bool = lock.withLock {
            if completion != nil { serviceLoss = loss }
            return completion != nil
        }
        guard isOpen else { return loss.cancel() }
        listen(PortalFileChooserRequest.handlePath(sender: bus.uniqueName, token: token))
        bus.accessCamera(token: token) { [self] in accepted($0) }
    }

    private func accepted(_ handle: String?) {
        guard let handle = handle else { return finish(.undetermined) }
        if lock.withLock({ completion != nil && response?.handle != handle }) { listen(handle) }
    }

    private func listen(_ handle: String) {
        let observation = bus.onResponse(handle: handle) { [weak self] in self?.answered($0) }
        let unused: PlatformObservation? = lock.withLock {
            guard completion != nil else { return observation }
            defer { response = (handle, observation) }
            return response?.observation
        }
        unused?.cancel()
    }

    private func answered(_ code: UInt32) {
        switch code {
        case 0: finish(.granted)
        case 1: finish(.denied)
        default: finish(.undetermined)
        }
    }

    private func finish(_ status: PlatformPermissionStatus) {
        lock.lock()
        let completion = self.completion, ended = [serviceLoss, response?.observation]
        self.completion = nil
        serviceLoss = nil
        response = nil
        lock.unlock()
        ended.forEach { $0?.cancel() }
        completion?(status)
    }
}
