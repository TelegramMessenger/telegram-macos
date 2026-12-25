import Foundation
import PlatformServices

enum LinuxPrograms {
    static let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":") + ["/usr/bin", "/usr/local/bin", "/bin"]

    static func path(of names: [String], in folders: [String] = folders) -> String? {
        names.lazy.flatMap { name in folders.lazy.filter { $0.hasPrefix("/") }.map { $0 + "/" + name } }.first(where: FileManager.default.isExecutableFile)
    }
}

struct LinuxSettingsCommand: Equatable {
    let programs: [String], arguments: [String]

    init?(_ page: PlatformSettingsPage, desktops: [String]) {
        let names = desktops.map { $0.lowercased() }
        if names.contains("gnome") {
            programs = ["gnome-control-center"]
            switch page {
            case .notifications: arguments = ["notifications"]
            case .microphone: arguments = ["privacy", "microphone"]
            case .camera: arguments = ["privacy", "camera"]
            }
        } else if names.contains("kde"), page != .camera {
            programs = ["systemsettings", "systemsettings5"]
            arguments = [page == .notifications ? "kcm_notifications" : "kcm_pulseaudio"]
        } else {
            return nil
        }
    }

    static func desktops(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        (environment["XDG_CURRENT_DESKTOP"] ?? "").split(separator: ":").map(String.init)
    }

    func start(in folders: [String]) -> Bool {
        guard let program = LinuxPrograms.path(of: programs, in: folders) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return (try? process.run()) != nil
    }
}
