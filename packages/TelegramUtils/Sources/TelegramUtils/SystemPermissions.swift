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

/// Opens the page of the system settings; false when this system has no such page or cannot show it, so a button can say so.
@discardableResult
public func openSystemSettings(_ category: SystemSettingsCategory) -> Bool {
    let workspace = Platform.current.workspace
    switch category {
    case .microphone:
        return workspace.openSettingsPage(.microphone)
    case .camera:
        return workspace.openSettingsPage(.camera)
    case .storage:
        workspace.launchApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/System Information.app"), activates: true, addsToRecentItems: true)
        return true
    case .inputMonitoring:
        guard #available(macOS 10.15, *) else { return openSystemSettings(.accessibility) }
        fallthrough
    case .sharing, .speechRecognition, .accessibility:
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(category.rawValue)") else { return false }
        return workspace.open(url)
    case .notifications:
        if workspace.openSettingsPage(.notifications) { return true }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") else { return false }
        return workspace.open(url)
    default:
        return false
    }
}
