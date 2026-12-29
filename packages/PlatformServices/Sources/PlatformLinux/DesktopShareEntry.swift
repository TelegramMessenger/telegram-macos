import Foundation
import PlatformServices

public struct DesktopShareEntry {
    public static let name = "org.telegram.ShareFiles.desktop"

    private let executable: String, icon: String?, marker: String
    var environment = ProcessInfo.processInfo.environment
    var home = NSHomeDirectory()
    var flatpakInfo = "/.flatpak-info"

    public init(executable: String, icon: String? = nil, marker: String) {
        (self.executable, self.icon, self.marker) = (executable, icon, marker)
    }

    @discardableResult
    public func writeOnce() -> Bool {
        guard environment["SNAP"]?.isEmpty != false, !FileManager.default.fileExists(atPath: flatpakInfo),
              let program = DesktopEntryText.executable(executable, alwaysQuote: true) ?? DesktopEntryText.shellExecutable(executable) else { return false }
        let folder = DesktopEntryText.directory("XDG_DATA_HOME", fallback: "/.local/share", environment: environment, home: home) + "/applications"
        let picture = icon.flatMap(DesktopEntryText.path).map { "Icon=\($0)\n" } ?? ""
        let entry = """
        [Desktop Entry]
        Type=Application
        Name=Send files with Telegram
        TryExec=\(program.path)
        Exec=\(program.command) \(PlatformShareEntry.option) %F
        \(picture)Terminal=false
        StartupWMClass=telegram

        """
        return PlatformShareEntry.write(to: folder + "/" + Self.name, for: executable, marker: marker, encoding: .utf8) {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            return Data(entry.utf8)
        }
    }
}
