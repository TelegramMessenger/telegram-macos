import Foundation
import AVFoundation
import IdentifiedEquatable
import TgVoipWebrtc
import Localization
import ColorPalette
import TelegramContext
import TelegramUtils
import SystemPermissions

public struct DesktopCapturerObjectWrapper : ValueEquatable {
    public func isValueEqual(to rhs: DesktopCapturerObjectWrapper) -> Bool {
        if !self.source.isEqual(rhs.source) {
            return false
        }
        if self.isAvailableToStream != rhs.isAvailableToStream {
            return false
        }
        return true
    }

    public let source: VideoSourceMac
    public let isAvailableToStream: Bool
    public init(source: VideoSourceMac, isAvailableToStream: Bool) {
        self.source = source
        self.isAvailableToStream = isAvailableToStream
    }
}

public final class CameraCaptureDevice : VideoSourceMac, ValueEquatable {
    public func isEqual(_ another: Any) -> Bool {
        if let another = another as? VideoSourceMac {
            return another.uniqueKey() == self.uniqueKey()
        } else {
            return false
        }
    }
    
    public let device: AVCaptureDevice
    public init(_ device: AVCaptureDevice) {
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
        return self.device == rhs.device
    }
}
