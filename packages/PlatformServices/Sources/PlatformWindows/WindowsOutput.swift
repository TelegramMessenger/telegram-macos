#if os(Windows)
import CRT
import WinSDK

public enum WindowsOutput {
    public static func prepare() {
        for (descriptor, name, stream) in [(Int32(1), STD_OUTPUT_HANDLE, stdout), (2, STD_ERROR_HANDLE, stderr)] {
            if let handle = GetStdHandle(name), handle != INVALID_HANDLE_VALUE, GetFileType(handle) != DWORD(FILE_TYPE_UNKNOWN), _fileno(stream) >= 0 { continue }
            var opened: UnsafeMutablePointer<FILE>?
            guard freopen_s(&opened, "NUL", "w", stream) == 0 else { return }
            if _fileno(stream) != descriptor { _dup2(_fileno(stream), descriptor) }
        }
    }
}
#endif
