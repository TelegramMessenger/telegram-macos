import Foundation
import SwiftSignalKit
import PlatformServices

public func requestMicrophonePermission() -> Signal<Bool, NoError> {
    return requestMediaPermission(.audio)
}
public func requestCameraPermission() -> Signal<Bool, NoError> {
    return requestMediaPermission(.video)
}
public func requestMediaPermission(_ device: PlatformCaptureDevice) -> Signal<Bool, NoError> {
    return Signal { subscriber in
        Platform.current.capturePermissions.request(device) { granted in
            subscriber.putNext(granted)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
}

public enum SystemSettingsCategory : String {
    case microphone = "Privacy_Microphone"
    case camera = "Privacy_Camera"
    case speechRecognition = "Privacy_SpeechRecognition"
    case storage = "Storage"
    case sharing = "Privacy_ScreenCapture"
    case accessibility = "Privacy_Accessibility"
    case inputMonitoring = "Privacy_ListenEvent"
    case notifications = "Notifications"
    case none = ""
}

public func openSystemSettings(_ category: SystemSettingsCategory) {
    switch category {
    case .microphone:
        Platform.current.workspace.openCapturePrivacySettings(for: .audio)
    case .camera:
        Platform.current.workspace.openCapturePrivacySettings(for: .video)
    case .storage:
        Platform.current.workspace.launchApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/System Information.app"), activates: true, addsToRecentItems: true)
    case .inputMonitoring:
        guard #available(macOS 10.15, *) else { return openSystemSettings(.accessibility) }
        fallthrough
    case .sharing, .speechRecognition, .accessibility:
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(category.rawValue)") {
            Platform.current.workspace.open(url)
        }
    case .notifications:
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            Platform.current.workspace.open(url)
        }
    default:
        break
    }
}
