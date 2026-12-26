import Foundation
#if os(Windows)
import WinSDK
#endif

enum WindowsRestart {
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

    static func start(program: String, programArguments: [String]) throws -> () -> Bool {
#if os(Windows)
        let shell = try WindowsProgram(command(program: program, programArguments: programArguments, systemDirectory: WindowsProgram.systemFolder).arguments)
        return { shell.isRunning }
#else
        throw CocoaError(.featureUnsupported)
#endif
    }
}
