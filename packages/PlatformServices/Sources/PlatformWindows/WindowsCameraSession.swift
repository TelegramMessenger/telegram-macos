import PlatformServices

public protocol WindowsCameraHost: AnyObject {
    func openMediaFoundationCamera(symbolicLink: String, sample: @escaping (PlatformVideoFrame, _ time100ns: Int64) -> Void, failed: @escaping (PlatformCameraFailure) -> Void) -> PlatformObservation?
}

public extension WindowsCaptureDevices {
    func makeCameraSession(uniqueID: String, permissions: PlatformCapturePermissions, host: WindowsCameraHost) -> PlatformCameraSession {
        PlatformCameraStream(permissions: permissions) { [self] receive in
            guard let link = cameraLink(uniqueID: uniqueID) else {
                receive(.failed(.deviceRemoved))
                return nil
            }
            return host.openMediaFoundationCamera(symbolicLink: link, sample: { frame, time100ns in
                let (time, overflow) = time100ns.multipliedReportingOverflow(by: 100)
                guard !overflow, time >= 0 else { return }
                receive(.frame(frame, timestampNanoseconds: time))
            }, failed: { receive(.failed($0)) })
        }
    }
}
