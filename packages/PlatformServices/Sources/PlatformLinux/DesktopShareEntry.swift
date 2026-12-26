import Foundation

public struct DesktopShareEntry {
    public static let name = "org.telegram.ShareFiles.desktop"

    private let executable: String, icon: String?, marker: String
    private let files = FileManager.default
    var environment = ProcessInfo.processInfo.environment
    var home = NSHomeDirectory()
    var flatpakInfo = "/.flatpak-info"

    public init(executable: String, icon: String? = nil, marker: String) {
        (self.executable, self.icon, self.marker) = (executable, icon, marker)
    }

    @discardableResult
    public func writeOnce() -> Bool {
        guard environment["SNAP"]?.isEmpty != false, !files.fileExists(atPath: flatpakInfo), !files.fileExists(atPath: marker), let executable = DesktopEntryText.executable(executable, alwaysQuote: true) else { return false }
        let data = environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.local/share"
        let path = data + "/applications/" + Self.name
        if !files.fileExists(atPath: path) {
            let picture = icon.flatMap(DesktopEntryText.path).map { "Icon=\($0)\n" } ?? ""
            let entry = """
            [Desktop Entry]
            Type=Application
            Name=Send files with Telegram
            TryExec=\(executable.path)
            Exec=\(executable.command) --share %F
            \(picture)Terminal=false
            StartupWMClass=telegram

            """
            do {
                try files.createDirectory(atPath: data + "/applications", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try Data(entry.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch {
                return false
            }
            files.createFile(atPath: marker, contents: Data())
            return true
        }
        files.createFile(atPath: marker, contents: Data())
        return false
    }
}
