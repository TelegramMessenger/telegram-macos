#if os(Windows)
import Foundation
import PlatformServices
import WinSDK

final class WindowsRegistryWatch: @unchecked Sendable {
    let key: HKEY?, changes, stop: HANDLE?

    init?(_ path: String) {
        (key, changes, stop) = (WindowsRegistryReader(access: REGSAM(KEY_NOTIFY)).openKey(path), CreateEventW(nil, false, false, nil), CreateEventW(nil, true, false, nil))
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
