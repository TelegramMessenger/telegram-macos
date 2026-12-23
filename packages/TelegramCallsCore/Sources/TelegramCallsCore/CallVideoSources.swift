import Foundation
import PlatformServices
import Strings
import TgVoipWebrtc

public final class CameraCaptureDevice : VideoSourceMac, ValueEquatable {
    public func isEqual(_ another: Any) -> Bool {
        if let another = another as? VideoSourceMac {
            return another.uniqueKey() == self.uniqueKey()
        } else {
            return false
        }
    }
    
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
