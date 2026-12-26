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

package final class PlatformPermissionWaiters {
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var waiting: [PlatformCaptureDevice: [(Bool) -> Void]] = [:]

    package init(deliver: @escaping (@escaping () -> Void) -> Void) { self.deliver = deliver }

    package func enqueue(_ device: PlatformCaptureDevice, _ completion: @escaping (Bool) -> Void) -> Bool {
        lock.withLock { defer { waiting[device, default: []].append(completion) }; return waiting[device] == nil }
    }

    package func finish(_ device: PlatformCaptureDevice, granted: Bool, beforeDeliver: (() -> Void)? = nil) {
        guard let completions = lock.withLock({ () -> [(Bool) -> Void]? in beforeDeliver?(); return waiting.removeValue(forKey: device) }) else { return }
        deliver { completions.forEach { $0(granted) } }
    }

    package func respond(_ granted: Bool, to completion: @escaping (Bool) -> Void) { deliver { completion(granted) } }
}

public extension PlatformCapturePermissions {
    func settingsPage(refused devices: [PlatformCaptureDevice]) -> PlatformSettingsPage {
        devices.first { status(of: $0) != .granted } == .video ? .camera : .microphone
    }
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
