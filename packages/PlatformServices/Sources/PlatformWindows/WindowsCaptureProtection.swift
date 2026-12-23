import PlatformServices

public final class WindowsCaptureProtection: PlatformCaptureProtection {
    private let affinity: UInt32
    private let setWindowDisplayAffinity: (UInt, UInt32) -> Bool
    private var protectedWindows = Set<UInt>()

    public init(build: Int, setWindowDisplayAffinity: @escaping (UInt, UInt32) -> Bool) {
        affinity = build >= 19041 ? 0x11 : 0x01
        self.setWindowDisplayAffinity = setWindowDisplayAffinity
    }

    public func setProtected(_ enabled: Bool, for target: PlatformCaptureTarget) -> Bool {
        guard case let .window(hwnd) = target else { return false }
        if protectedWindows.contains(hwnd) == enabled { return true }
        guard setWindowDisplayAffinity(hwnd, enabled ? affinity : 0) else { return false }
        if enabled {
            protectedWindows.insert(hwnd)
        } else {
            protectedWindows.remove(hwnd)
        }
        return true
    }

    public func windowWillClose(_ hwnd: UInt) {
        if protectedWindows.remove(hwnd) != nil {
            _ = setWindowDisplayAffinity(hwnd, 0)
        }
    }
}
