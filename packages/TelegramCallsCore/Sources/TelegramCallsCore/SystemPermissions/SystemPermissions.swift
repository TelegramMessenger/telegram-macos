import Foundation
import AVFoundation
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


public func requestMediaPermission(_ type: AVFoundation.AVMediaType) -> Signal<Bool, NoError> {
    if #available(OSX 10.14, *) {
        return Signal { subscriber in
            let status = AVCaptureDevice.authorizationStatus(for: type)
            var cancelled: Bool = false
            if status == .notDetermined {
                AVCaptureDevice.requestAccess(for: type, completionHandler: { authorized in
                    if !cancelled {
                        subscriber.putNext(authorized)
                        subscriber.putCompletion()
                    }
                })
            } else {
                subscriber.putNext(status == .authorized)
                subscriber.putCompletion()
            }
            return ActionDisposable {
                cancelled = true
            }
        } |> runOn(.concurrentDefaultQueue()) |> deliverOnMainQueue
    } else {
        return .single(true)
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
    case .storage:
        Platform.current.workspace.launchApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/System Information.app"), activates: true, addsToRecentItems: true)
    case .inputMonitoring:
        guard #available(macOS 10.15, *) else { return openSystemSettings(.accessibility) }
        fallthrough
    case .microphone, .camera, .sharing, .speechRecognition, .accessibility:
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
