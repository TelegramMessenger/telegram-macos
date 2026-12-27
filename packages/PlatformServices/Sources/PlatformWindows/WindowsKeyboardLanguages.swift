import Foundation
import PlatformServices

public final class WindowsKeyboardLanguages {
    public struct Layout: Equatable {
        public let handle: UInt64
        public let language: String?

        public init(handle: UInt64, languageTag: String? = nil) {
            self.handle = handle
            let id = UInt32(handle & 0xffff)
            let tag = handle == 0 ? nil : languageTag.flatMap(PlatformLanguageTag.languageCode)
            let locale = id & 0x3ff == 0 ? nil : NSLocale.localeIdentifier(fromWindowsLocaleCode: id)
            language = tag ?? locale.flatMap(PlatformLanguageTag.languageCode)
        }
    }

    public let keyboardSelectionDidChange = Notification.Name("PlatformWindows.keyboardSelectionDidChange")
    private let center: NotificationCenter
    private let lock = NSLock()
    private var selection: (active: Layout?, languages: [String]) = (nil, [])

    public init(center: NotificationCenter = .default) { self.center = center }

    public var keyboardLanguages: [String] { lock.withLock { selection.languages } }
    public var keyboardLanguage: String? { lock.withLock { selection.active?.language } }

    public func refresh(installed: [Layout], active: Layout?) {
        var seen = Set<String>()
        let languages = (installed + [active].compactMap { $0 }).compactMap {
            $0.handle == active?.handle ? active?.language : $0.language
        }.filter { seen.insert($0).inserted }
        let changed = lock.withLock {
            defer { selection = (active, languages) }
            return selection != (active, languages)
        }
        if changed { center.post(name: keyboardSelectionDidChange, object: self) }
    }
}

#if os(Windows)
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
