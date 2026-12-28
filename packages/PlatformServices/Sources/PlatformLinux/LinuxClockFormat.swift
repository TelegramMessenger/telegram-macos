import Foundation
import PlatformServices

public final class LinuxClockFormat {
    private let environment: [String: String]
    private let program: String
    private let key: [String]
    private var watch: PlatformObservation?

    public init?(_ environment: [String: String], home: String) {
        let desktops = Set((environment["XDG_CURRENT_DESKTOP"] ?? "").components(separatedBy: ":"))
        if desktops.contains("X-Cinnamon") {
            key = ["org.cinnamon.desktop.interface", "clock-use-24h"]
        } else if !desktops.isDisjoint(with: ["GNOME", "Unity", "Budgie", "Pantheon"]) {
            key = ["org.gnome.desktop.interface", "clock-format"]
        } else {
            return nil
        }
        let folders = (environment["PATH"] ?? "").components(separatedBy: ":")
        guard let program = LinuxPrograms.path(of: ["gsettings"], in: folders) else { return nil }
        (self.environment, self.program) = (environment, program)
        apply()
        let config = environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.config"
        watch = LinuxFileWatch([config + "/dconf/user"]) { [weak self] in self?.apply() }
    }

    deinit { watch?.cancel() }

    private func apply() {
        SystemLanguage.refresh(SystemLanguage(environment: environment, hours: hours()))
    }

    private func hours() -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["get"] + key
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let value = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        process.waitUntilExit()
        switch value {
        case "'24h'", "true": return "h23"
        case "'12h'", "false": return "h12"
        default: return ""
        }
    }
}
