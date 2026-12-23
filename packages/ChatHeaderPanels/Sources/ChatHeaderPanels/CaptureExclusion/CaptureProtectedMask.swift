import LoomAppKit
import PlatformServices

public enum CaptureProtectedMask {
    public static func update(on host: LoomHost, enabled: Bool) {
        if let view = host.appKitView, let layer = view.layer {
            Platform.current.captureProtection.setProtected(enabled, for: .layer(layer, width: Double(view.bounds.width), height: Double(view.bounds.height)))
        }
    }
}
