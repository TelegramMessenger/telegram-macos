import Foundation
import PlatformServices

public enum AudioNotification: String {
    case audioOutputDeviceDidChange
    case mixStereo

    public var stringValue: String {
        return "Audio" + rawValue
    }

    public var notificationName: NSNotification.Name {
        return NSNotification.Name(stringValue)
    }
}

public struct AudioListener {
    private static let registrationsLock = NSLock()
    private static var outputRegistrations: Int = 0
    private static var outputObservation: PlatformObservation?

    public static func retainOutputListener() {
        registrationsLock.lock()
        outputRegistrations += 1
        if outputObservation == nil {
            outputObservation = Platform.current.audio.observeDefaultOutput {
                NotificationCenter.default.post(name: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil)
            }
        }
        registrationsLock.unlock()
    }

    public static func releaseOutputListener() {
        registrationsLock.lock()
        outputRegistrations -= 1
        if outputRegistrations == 0 {
            outputObservation?.cancel()
            outputObservation = nil
        }
        registrationsLock.unlock()
    }
}
