import Foundation
import CoreGraphics
import CoreVideo
import SwiftSignalKit
import PlatformServices

public func requestMicrophonePermission() -> Signal<Bool, NoError> {
    return requestMediaPermission(.audio)
}
public func requestCameraPermission() -> Signal<Bool, NoError> {
    return requestMediaPermission(.video)
}
public func screenCaptureAvailable() -> Bool {
    if #available(macOS 13.0, *) {
        let stream = CGDisplayStream(dispatchQueueDisplay: CGMainDisplayID(), outputWidth: 1, outputHeight: 1, pixelFormat: Int32(kCVPixelFormatType_32BGRA), properties: nil, queue: DispatchQueue.main, handler: { _, _, _, _ in
        })
        _ = stream != nil
        return true
    } else {
        return false
    }
}

public func requestScreenCaptureAccess() -> Bool {
    if #available(OSX 11.0, *) {
        return CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
    } else {
        return screenCaptureAvailable()
    }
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
    case notifications = "Notifications"
    case none = ""
}

public func openSystemSettings(_ category: SystemSettingsCategory) {
    switch category {
    case .storage:
        Platform.current.workspace.launchApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/System Information.app"), activates: true, addsToRecentItems: true)
    case .microphone, .camera, .sharing, .speechRecognition:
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
