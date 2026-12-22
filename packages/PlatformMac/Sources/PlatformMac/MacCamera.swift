import AVFoundation
import CoreMediaIO
import PlatformServices

extension MacApplication {
    func mirrorsCameraPreview(deviceID: String) -> Bool {
        AVCaptureDevice(uniqueID: deviceID).map(MacCamera.mirrorsPreview) ?? false
    }
}

enum MacCamera {
    static func mirrorsPreview(_ device: AVCaptureDevice) -> Bool {
        guard device.hasMediaType(.video) else { return false }
        guard let id = device.value(forKey: "_connectionID") as? CMIOObjectID else { return true }
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyLatency),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
        )
        var dataSize: UInt32 = 0
        return CMIOObjectGetPropertyDataSize(id, &address, 0, nil, &dataSize) != OSStatus(kCMIOHardwareNoError)
    }
}
