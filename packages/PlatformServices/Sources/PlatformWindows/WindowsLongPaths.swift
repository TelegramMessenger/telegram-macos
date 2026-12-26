#if os(Windows)
import PlatformWindowsPathsNative

public enum WindowsLongPaths {
    public static func allow() { platform_windows_allow_long_paths() }
}
#endif
