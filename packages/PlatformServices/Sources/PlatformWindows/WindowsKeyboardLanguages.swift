#if os(Windows)
import PlatformServices
import WinSDK

public extension DesktopKeyLayoutHost {
    var keyLayouts: [DesktopKeyLayout] {
        let layout = GetKeyboardLayout(0)
        return [DesktopKeyLayout { scan in
            let key = MapVirtualKeyExW(UINT(scan), UINT(MAPVK_VSC_TO_VK_EX), layout)
            return UnicodeScalar(MapVirtualKeyExW(key, UINT(MAPVK_VK_TO_CHAR), layout) & 0xffff).map { String($0).lowercased() }
        }]
    }
}
#endif
