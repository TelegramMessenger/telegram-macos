import Foundation

package struct DesktopCaptureDevice: Equatable {
    package let id: String
    package let name: String

    package init(id: String, name: String) { (self.id, self.name) = (id, name) }
}

package final class DesktopCaptureInput: PlatformCaptureInput {
    package let uniqueID: String
    package let localizedName: String
    package let isConnected = true
    package let isSuspended = false
    package let capturesVideo: Bool
    package let capturesMuxedMedia = false

    package init(_ device: DesktopCaptureDevice, capturesVideo: Bool) {
        (uniqueID, localizedName, self.capturesVideo) = (device.id, device.name, capturesVideo)
    }
}
