#if os(Windows)
import Foundation
import WinSDK

public final class WindowsProgram {
    private let process: HANDLE, input: HANDLE

    public static let systemFolder: String = {
        var folder = [WCHAR](repeating: 0, count: Int(MAX_PATH))
        let length = Int(GetSystemDirectoryW(&folder, DWORD(folder.count)))
        return String(decoding: folder.prefix(length), as: UTF16.self)
    }()

    public init(_ command: String, in folder: URL? = nil) throws {
        var readEnd: HANDLE?, writeEnd: HANDLE?
        guard CreatePipe(&readEnd, &writeEnd, nil, 0), let readEnd, let writeEnd else { throw CocoaError(.executableNotLoadable) }
        defer { CloseHandle(readEnd) }
        let output = CreateFileW(Array("NUL".utf16) + [0], DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        defer { CloseHandle(output) }
        var startup = STARTUPINFOW(), info = PROCESS_INFORMATION(), command = Array(command.utf16) + [0]
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        startup.dwFlags = DWORD(STARTF_USESTDHANDLES)
        (startup.hStdInput, startup.hStdOutput, startup.hStdError) = (readEnd, output, output)
        let place = folder.flatMap(WindowsFilePath.windowsPath(from:)).map { Array($0.utf16) + [0] }
        guard folder == nil || place != nil,
              [readEnd, output].allSatisfy({ SetHandleInformation($0, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) }),
              CreateProcessW(nil, &command, nil, nil, true, DWORD(CREATE_NO_WINDOW), nil, place, &startup, &info) else {
            CloseHandle(writeEnd)
            throw CocoaError(.executableNotLoadable)
        }
        CloseHandle(info.hThread)
        (process, input) = (info.hProcess, writeEnd)
    }

    deinit { [process, input].forEach { CloseHandle($0) } }

    public var isRunning: Bool { WaitForSingleObject(process, 0) == WAIT_TIMEOUT }

    public func waitUntilExit() -> UInt32 {
        var status = DWORD.max
        WaitForSingleObject(process, INFINITE)
        GetExitCodeProcess(process, &status)
        return status
    }
}
#endif
