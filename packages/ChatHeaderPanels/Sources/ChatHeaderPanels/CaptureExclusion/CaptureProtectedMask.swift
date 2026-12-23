import LoomCore
import PlatformServices

public enum CaptureProtectedMask {
    public static func update(on host: LoomHost, enabled: Bool) {
        (host as? PlatformHost)?.protectFromCapture(enabled)
    }
}
