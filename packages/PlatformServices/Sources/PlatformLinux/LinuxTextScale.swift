import Foundation
import PlatformServices

/// "Large Text" of the desktop in a Wayland session. On X11 the desktop puts it into `Xft.dpi`, which the window's scale already follows.
public final class LinuxTextScale {
    private let watch: PlatformObservation?

    public init?(_ environment: [String: String], home: String, changed: @escaping (Double) -> Void) {
        guard environment["WAYLAND_DISPLAY"]?.isEmpty == false, let settings = LinuxInterfaceSettings(environment, home: home) else { return nil }
        watch = settings.follow("text-scaling-factor") { value in
            let factor = Double(value) ?? 1
            changed((0.5...3).contains(factor) ? factor : 1)
        }
    }

    deinit { watch?.cancel() }
}
