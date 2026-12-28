import Foundation
import PlatformServices

/// The interface settings of a GNOME or Cinnamon desktop, read with `gsettings` and followed by their file.
struct LinuxInterfaceSettings {
    let schema: String
    private let environment: [String: String]
    private let program: String
    private let database: String

    init?(_ environment: [String: String], home: String) {
        let desktops = Set((environment["XDG_CURRENT_DESKTOP"] ?? "").components(separatedBy: ":"))
        if desktops.contains("X-Cinnamon") {
            schema = "org.cinnamon.desktop.interface"
        } else if !desktops.isDisjoint(with: ["GNOME", "Unity", "Budgie", "Pantheon"]) {
            schema = "org.gnome.desktop.interface"
        } else {
            return nil
        }
        let folders = (environment["PATH"] ?? "").components(separatedBy: ":")
        guard let program = LinuxPrograms.path(of: ["gsettings"], in: folders) else { return nil }
        (self.environment, self.program) = (environment, program)
        let config = environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.config"
        database = config + "/dconf/user"
    }

    func follow(_ key: String, changed: @escaping (String) -> Void) -> PlatformObservation? {
        func read() { changed(value(key)) }
        read()
        return LinuxFileWatch([database], changed: read)
    }

    private func value(_ key: String) -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["get", schema, key]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let value = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        process.waitUntilExit()
        return value
    }
}
