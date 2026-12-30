#if os(Windows)
import Foundation
import WinSDK

public struct WindowsAutostart {
    static let name = "org.telegram.Autostart"

    private let command: String
    var folder = #"Software\Microsoft\Windows\CurrentVersion"#

    public init?(executable: String) {
        guard let program = WindowsFilePath.normalizeReturnedPath(executable.replacingOccurrences(of: "/", with: "\\", options: .literal)) else { return nil }
        command = "\"\(program)\""
        guard command.utf16.count <= WindowsShellLink.pathLimit else { return nil }
    }

    private var run: String { folder + #"\Run"# }
    private var approval: String { folder + #"\Explorer\StartupApproved\Run"# }

    public var isOn: Bool {
        let registry = WindowsRegistryReader(), mark = registry.value(Self.name, at: approval)?.1.first ?? 0
        return mark & 1 == 0 && registry.string(Self.name, at: run)?.lowercased().hasPrefix(command.lowercased()) == true
    }

    public func set(_ on: Bool) {
        let name = Array(Self.name.utf16) + [0], entry = Array(command.utf16) + [0]
        for key in [run, approval] { RegDeleteKeyValueW(HKEY_CURRENT_USER, Array(key.utf16) + [0], name) }
        if on { RegSetKeyValueW(HKEY_CURRENT_USER, Array(run.utf16) + [0], name, DWORD(REG_SZ), entry, DWORD(entry.count * 2)) }
    }
}
#endif
