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
