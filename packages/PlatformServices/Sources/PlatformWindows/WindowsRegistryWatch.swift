#if os(Windows)
import Foundation
import PlatformServices
import WinSDK

final class WindowsRegistryWatch: @unchecked Sendable {
    private let key: HKEY?, changes, stop: HANDLE?

    init?(_ path: String) {
        var opened: HKEY?
        let status = RegOpenKeyExW(HKEY_CURRENT_USER, Array(path.utf16) + [0], 0, REGSAM(KEY_NOTIFY), &opened)
        (key, changes, stop) = (status == ERROR_SUCCESS ? opened : nil, CreateEventW(nil, false, false, nil), CreateEventW(nil, true, false, nil))
        guard key != nil, changes != nil, stop != nil else { return nil }
    }

    deinit {
        if let key { RegCloseKey(key) }
        for case let event? in [changes, stop] { CloseHandle(event) }
    }

    func follow(_ changed: @escaping () -> Void) -> PlatformObservation {
        let thread = Thread { [self] in
            while RegNotifyChangeKeyValue(key, true, DWORD(REG_NOTIFY_CHANGE_LAST_SET), changes, true) == ERROR_SUCCESS {
                changed()
                guard WaitForMultipleObjects(2, [stop, changes], false, INFINITE) == WAIT_OBJECT_0 + 1 else { return }
            }
        }
        thread.name = "WindowsRegistryWatch"
        thread.start()
        return PlatformBlockObservation { [self] in SetEvent(stop) }
    }
}
#endif
