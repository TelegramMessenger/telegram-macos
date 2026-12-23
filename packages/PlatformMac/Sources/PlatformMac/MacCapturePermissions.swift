import AVFoundation
import PlatformServices

final class MacCapturePermissions: PlatformCapturePermissions {
    private let authorization: (AVMediaType) -> PlatformPermissionStatus
    private let askForAccess: (AVMediaType, @escaping (Bool) -> Void) -> Void

    init(authorization: @escaping (AVMediaType) -> PlatformPermissionStatus = MacCapturePermissions.authorization,
         askForAccess: @escaping (AVMediaType, @escaping (Bool) -> Void) -> Void = MacCapturePermissions.askForAccess) {
        self.authorization = authorization
        self.askForAccess = askForAccess
    }

    func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus { authorization(Self.mediaType(device)) }

    func request(_ device: PlatformCaptureDevice, completion: @escaping (_ granted: Bool) -> Void) {
        let type = Self.mediaType(device), authorization = self.authorization, askForAccess = self.askForAccess
        DispatchQueue.global().async {
            let answer = { (granted: Bool) in DispatchQueue.main.async { completion(granted) } }
            switch authorization(type) {
            case .undetermined: askForAccess(type, answer)
            case .denied: answer(false)
            case .granted: answer(true)
            }
        }
    }

    private static func mediaType(_ device: PlatformCaptureDevice) -> AVMediaType {
        switch device {
        case .audio: return .audio
        case .video: return .video
        }
    }

    static func authorization(_ type: AVMediaType) -> PlatformPermissionStatus {
        guard #available(macOS 10.14, *) else { return .granted }
        return status(AVCaptureDevice.authorizationStatus(for: type))
    }

    @available(macOS 10.14, *)
    static func status(_ status: AVAuthorizationStatus) -> PlatformPermissionStatus {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .undetermined
        default: return .denied
        }
    }

    static func askForAccess(_ type: AVMediaType, answer: @escaping (Bool) -> Void) {
        guard #available(macOS 10.14, *) else { return answer(true) }
        AVCaptureDevice.requestAccess(for: type, completionHandler: answer)
    }
}
