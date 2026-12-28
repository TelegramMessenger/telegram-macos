import Foundation
#if os(Windows)
import WinSDK
#endif

public struct WindowsDownloadMark {
    static let content = Array("[ZoneTransfer]\r\nZoneId=3\r\n".utf8)

    private let isAllowed: () -> Bool
    private let write: (_ content: [UInt8], _ stream: String, _ file: String) -> Void

    private let read: (_ stream: String) -> Data?

    init(isAllowed: @escaping () -> Bool, write: @escaping (_ content: [UInt8], _ stream: String, _ file: String) -> Void,
         read: @escaping (_ stream: String) -> Data? = { FileHandle(forReadingAtPath: $0)?.readData(ofLength: WindowsDownloadMark.content.count + 1) }) {
        (self.isAllowed, self.write, self.read) = (isAllowed, write, read)
    }

    func apply(to file: URL) {
        guard let target = Self.target(of: file), isAllowed() else { return }
        write(Self.content, target + ":Zone.Identifier", target)
    }

    func isMarked(_ file: URL) -> Bool {
        Self.target(of: file).map { read($0 + ":Zone.Identifier") == Data(Self.content) } ?? false
    }

    private static func target(of file: URL) -> String? {
        WindowsFilePath.windowsPath(from: file).map { "\\\\?\\" + ($0.hasPrefix("\\\\") ? "UNC" + $0.dropFirst() : $0) }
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
