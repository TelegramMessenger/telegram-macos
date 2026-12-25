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

#if canImport(TgVoipWebrtc)
import TgVoipWebrtc

public typealias CallVideoSource = VideoSourceMac

public func callScreenSources() -> (screens: [CallVideoSource], windows: [CallVideoSource]) {
    return (DesktopCaptureSourceManagerMac(_s: ()).list(), DesktopCaptureSourceManagerMac(_w: ()).list())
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
public protocol CallVideoSource: AnyObject {
    func deviceIdKey() -> String
    func title() -> String
    func uniqueKey() -> String
}

public var callScreenSources: () -> (screens: [CallVideoSource], windows: [CallVideoSource]) = { ([], []) }

extension CameraCaptureDevice: CallVideoSource {}
#endif
