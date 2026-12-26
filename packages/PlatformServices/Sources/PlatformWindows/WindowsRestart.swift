import Foundation
#if os(Windows)
import WinSDK
#endif

final class WindowsRestart {
    private let waiting: () -> Bool

    static func command(program: String, programArguments: [String], systemDirectory: String) -> (shell: String, arguments: String) {
        let text = { (value: String) in "([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\(Data(value.utf8).base64EncodedString())')))" }
        let quoted = programArguments.map { "\"\($0)\(String(repeating: "\\", count: $0.reversed().prefix { $0 == "\\" }.count))\"" }.joined(separator: " ")
        let script = "[Console]::In.ReadToEnd() | Out-Null; Start-Process -FilePath \(text(program))\(quoted.isEmpty ? "" : " -ArgumentList " + text(quoted))"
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

    init(program: String, programArguments: [String]) throws {
        var readEnd: HANDLE?
        var output: HANDLE?
        guard CreatePipe(&readEnd, &output, nil, 0), let readEnd, let output else {
            throw CocoaError(.executableNotLoadable)
        }
        defer { CloseHandle(readEnd) }
        guard SetHandleInformation(output, HANDLE_FLAG_INHERIT, 0), SetHandleInformation(readEnd, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) else {
            CloseHandle(output)
            throw CocoaError(.executableNotLoadable)
        }
        var system = [WCHAR](repeating: 0, count: 32768)
        let systemLength = GetSystemDirectoryW(&system, DWORD(system.count))
        guard systemLength > 0, Int(systemLength) < system.count else {
            CloseHandle(output)
            throw CocoaError(.executableNotLoadable)
        }
        let systemDirectory = String(decoding: system.prefix(Int(systemLength)), as: UTF16.self)
        let commandParts = Self.command(program: program, programArguments: programArguments, systemDirectory: systemDirectory)
        var command = Array(commandParts.arguments.utf16) + [0]
        let nullPath = Array("NUL".utf16) + [0]
        guard let nullOutput = CreateFileW(nullPath, DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil),
              nullOutput != INVALID_HANDLE_VALUE else {
            CloseHandle(output)
            throw CocoaError(.executableNotLoadable)
        }
        defer { CloseHandle(nullOutput) }
        guard SetHandleInformation(nullOutput, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) else {
            CloseHandle(output)
            throw CocoaError(.executableNotLoadable)
        }
        var startup = STARTUPINFOW()
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        startup.dwFlags = DWORD(STARTF_USESTDHANDLES)
        startup.hStdInput = readEnd
        startup.hStdOutput = nullOutput
        startup.hStdError = nullOutput
        var info = PROCESS_INFORMATION()
        let started = CreateProcessW(nil, &command, nil, nil, true, DWORD(CREATE_NO_WINDOW), nil, nil, &startup, &info)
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
