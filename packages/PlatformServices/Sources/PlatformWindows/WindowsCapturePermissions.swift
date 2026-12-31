import Foundation
import PlatformServices

public enum WindowsCapabilityAccess: Int32, Sendable {
    case deniedBySystem = 0, notDeclaredByApp = 1, deniedByUser = 2, userPromptRequired = 3, allowed = 4
}

public protocol WindowsCaptureHost: AnyObject {
    func access(to device: PlatformCaptureDevice) -> Int32?
    func requestAccess(to device: PlatformCaptureDevice, reply: @escaping (_ status: Int32?) -> Void)
}

public final class WindowsCapturePermissions: PlatformCapturePermissions {
    private let host: WindowsCaptureHost
    private let waiters: PlatformPermissionWaiters

    public init(host: WindowsCaptureHost, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.host = host
        waiters = PlatformPermissionWaiters(deliver: deliver)
    }

    public func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus { Self.meaning(of: host.access(to: device)) }

    public func request(_ device: PlatformCaptureDevice, completion: @escaping (_ granted: Bool) -> Void) {
        let known = status(of: device)
        guard known == .undetermined else { return waiters.respond(known == .granted, to: completion) }
        if waiters.enqueue(device, completion) {
            host.requestAccess(to: device) { [self] in waiters.finish(device, granted: Self.meaning(of: $0) == .granted) }
        }
    }

    private static func meaning(of status: Int32?) -> PlatformPermissionStatus {
        guard let status else { return .granted }
        switch WindowsCapabilityAccess(rawValue: status) {
        case .allowed: return .granted
        case .userPromptRequired: return .undetermined
        case .deniedBySystem, .deniedByUser, .notDeclaredByApp, nil: return .denied
        }
    }
}
