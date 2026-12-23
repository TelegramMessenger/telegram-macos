import PlatformServices

public enum LinuxCameraConnection {
    case connected(PlatformObservation)
    case useV4L2
    case failed(PlatformCameraFailure)
}

public protocol LinuxCameraHost: AnyObject {
    func openPipeWireCamera(uniqueID: String, videoNode: UInt32?, receive: @escaping (PlatformCameraEvent) -> Void) -> LinuxCameraConnection
    func openV4L2Camera(node: UInt32, receive: @escaping (PlatformCameraEvent) -> Void) -> PlatformObservation?
}

public extension LinuxCaptureDevices {
    func makeCameraSession(uniqueID: String, permissions: PlatformCapturePermissions, host: LinuxCameraHost) -> PlatformCameraSession {
        PlatformCameraStream(permissions: permissions) { [self] receive in
            let node = videoNode(uniqueID: uniqueID)
            switch host.openPipeWireCamera(uniqueID: uniqueID, videoNode: node, receive: receive) {
            case let .connected(stream): return stream
            case let .failed(reason):
                receive(.failed(reason))
                return nil
            case .useV4L2:
                guard let node else {
                    receive(.failed(.deviceRemoved))
                    return nil
                }
                return host.openV4L2Camera(node: node, receive: receive)
            }
        }
    }
}
