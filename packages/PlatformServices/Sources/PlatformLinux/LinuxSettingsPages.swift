import Foundation
import PlatformServices

/// Starts a program by its name; true when it started. Tests give it a fake.
public protocol LinuxProgramStarter: AnyObject {
    func start(_ program: String, arguments: [String]) -> Bool
}

/// Finds the program in the folders and starts it without waiting, with no input and no output.
public final class LinuxProcessStarter: LinuxProgramStarter {
    private let folders: [String]

    public init(folders: [String] = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":") + ["/usr/bin", "/usr/local/bin", "/bin"]) {
        self.folders = folders.filter { $0.hasPrefix("/") }
    }

    public func start(_ program: String, arguments: [String]) -> Bool {
        guard !program.contains("/"),
              let path = folders.lazy.map({ $0 + "/" + program }).first(where: FileManager.default.isExecutableFile) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in }
        return (try? process.run()) != nil
    }
}

/// Which settings program of the running desktop shows a page, GNOME or KDE; any other desktop has none.
public struct LinuxSettingsCommand: Equatable {
    public let programs: [String]
    public let arguments: [String]

    public static func command(for page: PlatformSettingsPage, desktops: [String]) -> LinuxSettingsCommand? {
        let names = desktops.map { $0.lowercased() }
        if names.contains("gnome") {
            switch page {
            case .notifications: return LinuxSettingsCommand(programs: ["gnome-control-center"], arguments: ["notifications"])
            case .microphone: return LinuxSettingsCommand(programs: ["gnome-control-center"], arguments: ["privacy", "microphone"])
            case .camera: return LinuxSettingsCommand(programs: ["gnome-control-center"], arguments: ["privacy", "camera"])
            }
        }
        if names.contains("kde") {
            switch page {
            case .notifications: return LinuxSettingsCommand(programs: ["systemsettings", "systemsettings5"], arguments: ["kcm_notifications"])
            case .microphone: return LinuxSettingsCommand(programs: ["systemsettings", "systemsettings5"], arguments: ["kcm_pulseaudio"])
            case .camera: return nil
            }
        }
        return nil
    }

    public static func desktops(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        (environment["XDG_CURRENT_DESKTOP"] ?? "").split(separator: ":").map(String.init)
    }
}
