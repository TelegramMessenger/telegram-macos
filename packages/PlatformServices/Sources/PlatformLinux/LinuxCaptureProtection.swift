import PlatformServices

public final class LinuxCaptureProtection: PlatformCaptureProtection {
    private let hyprlandRequest: (String) -> String

    public init(hyprlandRequest: @escaping (String) -> String) {
        self.hyprlandRequest = hyprlandRequest
    }

    public func setProtected(_ enabled: Bool, for target: PlatformCaptureTarget) -> Bool {
        guard case let .window(address) = target else { return false }
        let value = enabled ? "1" : "unset"
        return hyprlandRequest("/dispatch setprop address:0x\(String(address, radix: 16)) no_screen_share \(value)") == "ok"
    }
}
