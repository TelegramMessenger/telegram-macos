import Foundation
#if os(Windows)
import WinSDK
#endif

final class WindowsRestart {
    private let waiting: () -> Bool

    static func command(program: String, systemDirectory: String) -> (shell: String, arguments: String) {
        let pathData = Data(program.utf8).base64EncodedString()
        let script = "[Console]::In.ReadToEnd() | Out-Null; Start-Process -FilePath ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\(pathData)')))"
        let encoded = Data(script.utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] }).base64EncodedString()
        let shell = systemDirectory + "\\WindowsPowerShell\\v1.0\\powershell.exe"
        return (shell, "\"\(shell)\" -NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand \(encoded)")
    }

    static func currentProgram() -> String? {
#if os(Windows)
        var buffer = [WCHAR](repeating: 0, count: 32768)
        let length = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        guard length > 0, Int(length) < buffer.count else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
#else
        return Bundle.main.executableURL?.path
#endif
    }

#if os(Windows)
    private let process: HANDLE?
    private let writeEnd: HANDLE?

    init(program: String) throws {
        var readEnd: HANDLE?
        var output: HANDLE?
        guard CreatePipe(&readEnd, &output, nil, 0), let readEnd, let output else {
            throw CocoaError(.executableNotLoadable)
        }
        guard SetHandleInformation(output, HANDLE_FLAG_INHERIT, 0) else {
            CloseHandle(readEnd)
            CloseHandle(output)
            throw CocoaError(.executableNotLoadable)
        }
        guard SetHandleInformation(readEnd, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) else {
            CloseHandle(readEnd)
            CloseHandle(output)
            throw CocoaError(.executableNotLoadable)
        }
        var system = [WCHAR](repeating: 0, count: 32768)
        let systemLength = GetSystemDirectoryW(&system, DWORD(system.count))
        guard systemLength > 0, Int(systemLength) < system.count else {
            CloseHandle(readEnd)
            CloseHandle(output)
            throw CocoaError(.executableNotLoadable)
        }
        let systemDirectory = String(decoding: system.prefix(Int(systemLength)), as: UTF16.self)
        let commandParts = Self.command(program: program, systemDirectory: systemDirectory)
        var command = Array(commandParts.arguments.utf16) + [0]
        let handles = [readEnd]
        var attributeSize: SIZE_T = 0
        _ = InitializeProcThreadAttributeList(nil, 1, 0, &attributeSize)
        guard attributeSize > 0, let byteCount = Int(exactly: attributeSize), byteCount <= 1 << 20 else {
            CloseHandle(readEnd)
            CloseHandle(output)
            throw CocoaError(.executableNotLoadable)
        }
        let wordCount = (byteCount + 7) / 8
        var attributes = [UInt64](repeating: 0, count: wordCount)
        var startup = STARTUPINFOEXW()
        startup.StartupInfo.cb = DWORD(MemoryLayout<STARTUPINFOEXW>.size)
        startup.StartupInfo.dwFlags = DWORD(STARTF_USESTDHANDLES)
        startup.StartupInfo.hStdInput = readEnd
        startup.StartupInfo.hStdOutput = nil
        startup.StartupInfo.hStdError = nil
        var info = PROCESS_INFORMATION()
        let started: Bool = attributes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return false }
            let list = OpaquePointer(base)
            guard InitializeProcThreadAttributeList(list, 1, 0, &attributeSize) else { return false }
            defer { DeleteProcThreadAttributeList(list) }
            let bytes = handles.count * MemoryLayout<HANDLE>.stride
            let updated = handles.withUnsafeBytes { values in
                UpdateProcThreadAttribute(list, 0, DWORD_PTR(0x00020002), values.baseAddress.map { UnsafeMutableRawPointer(mutating: $0) }, SIZE_T(bytes), nil, nil)
            }
            guard updated else { return false }
            startup.lpAttributeList = list
            return command.withUnsafeMutableBufferPointer { command in
                CreateProcessW(nil, command.baseAddress, nil, nil, true,
                               DWORD(EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW), nil, nil,
                               &startup.StartupInfo, &info)
            }
        }
        CloseHandle(readEnd)
        guard started, let process = info.hProcess else {
            if let thread = info.hThread { CloseHandle(thread) }
            CloseHandle(output)
            throw CocoaError(.executableNotLoadable)
        }
        if let thread = info.hThread { CloseHandle(thread) }
        self.process = process
        self.writeEnd = output
        waiting = { WaitForSingleObject(process, 0) == WAIT_TIMEOUT }
    }

    init(waiting: @escaping () -> Bool) {
        process = nil
        writeEnd = nil
        self.waiting = waiting
    }

    deinit {
        if let process { CloseHandle(process) }
        if let writeEnd { CloseHandle(writeEnd) }
    }
#else
    init(waiting: @escaping () -> Bool) { self.waiting = waiting }
#endif

    var isWaiting: Bool { waiting() }
}
