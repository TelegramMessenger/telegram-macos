import Foundation
#if os(Windows)
import WinSDK
#endif

public struct WindowsDownloadMark {
    private static let content = Array("[ZoneTransfer]\r\nZoneId=3\r\n".utf8)

    private let isAllowed: () -> Bool
    private let write: (_ content: [UInt8], _ stream: String, _ file: String) -> Void

    init(isAllowed: @escaping () -> Bool, write: @escaping (_ content: [UInt8], _ stream: String, _ file: String) -> Void) {
        self.isAllowed = isAllowed
        self.write = write
    }

    func apply(to file: URL) {
        guard let path = WindowsFilePath.windowsPath(from: file), isAllowed() else { return }
        let target = "\\\\?\\" + (path.hasPrefix("\\\\") ? "UNC" + path.dropFirst() : path)
        write(Self.content, target + ":Zone.Identifier", target)
    }
}

public extension WindowsDownloadMark {
    static var system: WindowsDownloadMark? {
        #if os(Windows)
        return WindowsDownloadMark(isAllowed: isAllowedByPolicy, write: writeStream)
        #else
        return nil
        #endif
    }
}

#if os(Windows)
extension WindowsDownloadMark {
    private static func isAllowedByPolicy() -> Bool {
        let key = Array("Software\\Microsoft\\Windows\\CurrentVersion\\Policies\\Attachments".utf16) + [0]
        let name = Array("SaveZoneInformation".utf16) + [0]
        var value: DWORD = 0
        var size = DWORD(MemoryLayout<DWORD>.size)
        let status = RegGetValueW(HKEY_CURRENT_USER, key, name, DWORD(RRF_RT_REG_DWORD), nil, &value, &size)
        return status != ERROR_SUCCESS || value != 1
    }

    private static func open(_ path: String, access: DWORD, disposition: Int32) -> HANDLE? {
        let handle = CreateFileW(Array(path.utf16) + [0], access, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(disposition), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        return handle == INVALID_HANDLE_VALUE ? nil : handle
    }

    static func writeStream(_ content: [UInt8], _ stream: String, _ file: String) {
        guard let saved = open(file, access: GENERIC_READ, disposition: OPEN_EXISTING) else { return }
        defer { CloseHandle(saved) }
        guard let mark = open(stream, access: DWORD(GENERIC_WRITE), disposition: CREATE_ALWAYS) else { return }
        defer { CloseHandle(mark) }
        var count: DWORD = 0
        WriteFile(mark, content, DWORD(content.count), &count, nil)
    }
}
#endif
