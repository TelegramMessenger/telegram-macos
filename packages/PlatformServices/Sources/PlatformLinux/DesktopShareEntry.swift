import Foundation
import PlatformServices

public struct DesktopShareEntry {
    public static let name = "org.telegram.ShareFiles.desktop"

    private let executable: String, icon: String?, marker: String
    var environment = ProcessInfo.processInfo.environment
    var home = NSHomeDirectory(), flatpakInfo = "/.flatpak-info"

    public init(executable: String, icon: String? = nil, marker: String) {
        (self.executable, self.icon, self.marker) = (executable, icon, marker)
    }

    @discardableResult
    public func writeOnce() -> Bool {
        func identity(_ path: String) -> String? {
            guard let program = DesktopEntryText.shareExecutable(path) else { return nil }
            return "\nTryExec=\(program.path)\nExec=\(program.command) \(PlatformShareEntry.option) %F\n"
        }
        guard environment["SNAP"]?.isEmpty != false, !FileManager.default.fileExists(atPath: flatpakInfo), let command = identity(executable) else { return false }
        let folder = DesktopEntryText.directory("XDG_DATA_HOME", fallback: "/.local/share", environment: environment, home: home) + "/applications"
        return PlatformShareEntry.write(to: folder + "/" + Self.name, for: executable, marker: marker, encoding: .utf8, identity: identity) {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let picture = icon.flatMap(DesktopEntryText.path).map { "Icon=\($0)\n" } ?? ""
            return Data("\(DesktopEntryText.header)Send files with Telegram\(command)\(picture)Terminal=false\nStartupWMClass=telegram\n".utf8)
        }
    }
}
