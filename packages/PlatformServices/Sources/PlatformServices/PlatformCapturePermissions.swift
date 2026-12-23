import Foundation

public enum PlatformCaptureDevice: Hashable {
    case audio, video
}

public enum PlatformPermissionStatus: Hashable {
    case undetermined, denied, granted
}

public protocol PlatformCapturePermissions: AnyObject {
    func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus
    func request(_ device: PlatformCaptureDevice, completion: @escaping (_ granted: Bool) -> Void)
}

public final class HeadlessCapturePermissions: PlatformCapturePermissions {
    public var statuses: [PlatformCaptureDevice: PlatformPermissionStatus]

    public init(statuses: [PlatformCaptureDevice: PlatformPermissionStatus] = [:]) {
        self.statuses = statuses
    }

    public func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus { statuses[device] ?? .denied }

    public func request(_ device: PlatformCaptureDevice, completion: @escaping (_ granted: Bool) -> Void) {
        let granted = status(of: device) == .granted
        DispatchQueue.main.async { completion(granted) }
    }
}
