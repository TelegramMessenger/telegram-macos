import Foundation

public struct DesktopAutostart {
    public static let name = "org.telegram.Autostart"

    private let executable: String
    var environment = ProcessInfo.processInfo.environment
    var home = NSHomeDirectory()

    public init(executable: String) { self.executable = executable }

    private var path: String { DesktopEntryText.directory("XDG_CONFIG_HOME", fallback: "/.config", environment: environment, home: home) + "/autostart/" + Self.name + ".desktop" }

    public var isOn: Bool {
        guard let program = DesktopEntryText.executable(executable, alwaysQuote: true), let data = FileManager.default.contents(atPath: path) else { return false }
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        return lines.contains("TryExec=" + program.path) && !lines.contains("Hidden=true") && !lines.contains("X-GNOME-Autostart-enabled=false")
    }

    public func set(_ on: Bool) {
        guard on, let program = DesktopEntryText.executable(executable, alwaysQuote: true) else { return remove() }
        DesktopEntryText.write(Data("[Desktop Entry]\nType=Application\nName=Telegram\nTryExec=\(program.path)\nExec=\(program.command)\nTerminal=false\n".utf8), to: path)
    }

    private func remove() { try? FileManager.default.removeItem(atPath: path) }
}
