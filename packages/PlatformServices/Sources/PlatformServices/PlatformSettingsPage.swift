import Foundation

/// The pages of the system settings that a button of the app leads to. A platform opens the page when it can and answers false when it has none.
public enum PlatformSettingsPage: String, CaseIterable {
    case notifications, microphone, camera

    /// The device behind a privacy page; the notifications page has none.
    public var captureDevice: PlatformCaptureDevice? {
        switch self {
        case .microphone: return .audio
        case .camera: return .video
        case .notifications: return nil
        }
    }
}
