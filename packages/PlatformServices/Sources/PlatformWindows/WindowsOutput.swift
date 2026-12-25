#if os(Windows)
import CRT
import WinSDK

public enum WindowsOutput {
    public static func prepare() {
        for (descriptor, name) in [(Int32(1), STD_OUTPUT_HANDLE), (2, STD_ERROR_HANDLE)] {
            if let handle = GetStdHandle(name), handle != INVALID_HANDLE_VALUE, GetFileType(handle) != DWORD(FILE_TYPE_UNKNOWN) { continue }
            guard let empty = CreateFileW(Array("NUL".utf16) + [0], DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING), 0, nil), empty != INVALID_HANDLE_VALUE else { return }
            let opened = _open_osfhandle(Int(bitPattern: empty), _O_WRONLY)
            guard opened >= 0 else {
                CloseHandle(empty)
                return
            }
            if opened != descriptor {
                _dup2(opened, descriptor)
                _close(opened)
            }
        }
    }
}
#endif
