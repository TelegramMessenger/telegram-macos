import Foundation
import PlatformServices

public protocol WindowsCaptureHost: AnyObject {
    func access(to device: PlatformCaptureDevice) -> Int32?
    func requestAccess(to device: PlatformCaptureDevice, reply: @escaping (_ status: Int32?) -> Void)
}

public final class WindowsCapturePermissions: PlatformCapturePermissions {
    private let host: WindowsCaptureHost
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var waiting: [PlatformCaptureDevice: [(Bool) -> Void]] = [:]

    public init(host: WindowsCaptureHost, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.host = host
        self.deliver = deliver
    }

    public func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus { Self.meaning(of: host.access(to: device)) }

    public func request(_ device: PlatformCaptureDevice, completion: @escaping (_ granted: Bool) -> Void) {
        let known = status(of: device)
        guard known == .undetermined else { return deliver { completion(known == .granted) } }
        let isFirst: Bool = lock.withLock {
            defer { waiting[device, default: []].append(completion) }
            return waiting[device] == nil
        }
        if isFirst { host.requestAccess(to: device) { [self] in finish(device, Self.meaning(of: $0) == .granted) } }
    }

    private func finish(_ device: PlatformCaptureDevice, _ granted: Bool) {
        guard let completions = lock.withLock({ waiting.removeValue(forKey: device) }) else { return }
        deliver { completions.forEach { $0(granted) } }
    }

    private static func meaning(of status: Int32?) -> PlatformPermissionStatus {
        guard let status = status else { return .granted }
        switch WindowsCapabilityAccess(rawValue: status) {
        case .allowed: return .granted
        case .userPromptRequired: return .undetermined
        case .deniedBySystem, .deniedByUser, .notDeclaredByApp, nil: return .denied
        }
    }
}
