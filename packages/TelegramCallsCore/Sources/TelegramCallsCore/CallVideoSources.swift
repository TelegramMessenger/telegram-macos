import Foundation
import PlatformServices
import Strings

public final class CameraCaptureDevice: ValueEquatable {
    public let device: PlatformCaptureInput
    public init(_ device: PlatformCaptureInput) {
        self.device = device
    }
    public func deviceIdKey() -> String {
        return self.device.uniqueID
    }
    public func title() -> String {
        return device.localizedName
    }
    public func uniqueKey() -> String {
        return self.device.uniqueID
    }
    public func isValueEqual(to rhs: CameraCaptureDevice) -> Bool {
        return self.device.uniqueID == rhs.device.uniqueID
    }
}

public struct DesktopCaptureSource: Equatable {
    public let key: String
    public let title: String
    public let deviceId: String

    public init(key: String, title: String, deviceId: String) {
        self.key = key
        self.title = title
        self.deviceId = deviceId
    }
}

#if canImport(TgVoipWebrtc)
import TgVoipWebrtc

public typealias CallCaptureSource = VideoSourceMac

extension DesktopCaptureSource {
    public static func screens() -> [DesktopCaptureSource] {
        return DesktopCaptureSourceManagerMac(_s: ()).list().map { DesktopCaptureSource(key: $0.uniqueKey(), title: $0.title(), deviceId: $0.deviceIdKey()) }
    }
    public static func windows() -> [DesktopCaptureSource] {
        return DesktopCaptureSourceManagerMac(_w: ()).list().map { DesktopCaptureSource(key: $0.uniqueKey(), title: $0.title(), deviceId: $0.deviceIdKey()) }
    }
}

extension CameraCaptureDevice: VideoSourceMac {
    public func isEqual(_ another: Any) -> Bool {
        if let another = another as? VideoSourceMac {
            return another.uniqueKey() == self.uniqueKey()
        } else {
            return false
        }
    }
}
#else
public protocol CallCaptureSource {
    func deviceIdKey() -> String
    func uniqueKey() -> String
}

extension DesktopCaptureSource: CallCaptureSource {
    public func deviceIdKey() -> String {
        return self.deviceId
    }
    public func uniqueKey() -> String {
        return self.key
    }
    public static func screens() -> [DesktopCaptureSource] {
        return []
    }
    public static func windows() -> [DesktopCaptureSource] {
        return []
    }
}

extension CameraCaptureDevice: CallCaptureSource {}
#endif
