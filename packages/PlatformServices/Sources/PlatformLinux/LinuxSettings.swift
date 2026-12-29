import Foundation
import PlatformServices

enum LinuxPrograms {
    static let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":") + ["/usr/bin", "/usr/local/bin", "/bin"]

    static func isExecutableFile(_ path: String, in files: FileManager = .default) -> Bool {
        var isDirectory = ObjCBool(false)
        return files.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue && files.isExecutableFile(atPath: path)
    }

    static func path(of names: [String], in folders: [String] = folders) -> String? {
        names.lazy.flatMap { name in folders.lazy.filter { $0.hasPrefix("/") }.map { $0 + "/" + name } }.first { isExecutableFile($0) }
    }
}

struct LinuxSettings {
    private typealias Desktop = (start: String, pages: [PlatformSettingsPage: [String]])

    private static let desktops: [String: Desktop] = [
        "GNOME": ("gnome-control-center", [
            .notifications: ["gnome-control-center notifications"],
            .microphone: ["gnome-control-center microphone", "gnome-control-center sound"],
            .camera: ["gnome-control-center camera", "gnome-control-center privacy camera"],
        ]),
        "Budgie": ("budgie-control-center", [.notifications: ["budgie-control-center notifications"], .microphone: ["budgie-control-center sound"]]),
        "KDE": ("systemsettings", [
            .notifications: ["systemsettings kcm_notifications", "systemsettings5 kcm_notifications"], .microphone: ["systemsettings kcm_pulseaudio", "systemsettings5 kcm_pulseaudio"],
            .camera: ["systemsettings kcm_app-permissions"],
        ]),
        "X-Cinnamon": ("cinnamon-settings", [.notifications: ["cinnamon-settings notifications"], .microphone: ["cinnamon-settings sound"]]),
        "MATE": ("mate-control-center", [.notifications: ["mate-notification-properties"], .microphone: ["mate-volume-control"]]),
        "XFCE": ("xfce4-settings-manager", [.notifications: ["xfce4-notifyd-config"], .microphone: ["pavucontrol"]]),
        "LXQt": ("lxqt-config", [.notifications: ["lxqt-config-notificationd"], .microphone: ["pavucontrol-qt"]]),
        "COSMIC": ("cosmic-settings", [.microphone: ["cosmic-settings sound"]]),
    ]

    private let current: [Desktop]
    private let programs: [String]
    private let panels: [String]

    init(_ environment: [String: String]) {
        func folders(_ name: String, _ usual: String) -> [String] {
            let written = environment[name].flatMap { $0.isEmpty ? nil : $0 } ?? usual
            return written.components(separatedBy: ":").filter { $0.hasPrefix("/") }
        }
        current = (environment["XDG_CURRENT_DESKTOP"] ?? "").components(separatedBy: ":").compactMap { Self.desktops[$0] }
        programs = folders("PATH", "/usr/local/bin:/usr/bin:/bin")
        panels = folders("XDG_DATA_DIRS", "/usr/local/share:/usr/share").map { $0 + "/applications/" }
    }

    func open(_ page: PlatformSettingsPage) -> Bool {
        guard [.notifications, .microphone, .camera].contains(page) else { return false }
        let commands = current.flatMap { $0.pages[page] ?? [] } + current.map(\.start)
        return commands.lazy.map { $0.components(separatedBy: " ") }.contains(where: start)
    }

    private func start(_ command: [String]) -> Bool {
        guard hasPanel(command), let path = LinuxPrograms.path(of: [command[0]], in: programs) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = Array(command.dropFirst())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return (try? process.run()) != nil
    }

    private func hasPanel(_ command: [String]) -> Bool {
        guard command.count > 1, let end = command[0].range(of: "-control-center") else { return true }
        let panel = "\(command[0][..<end.lowerBound])-\(command[1])-panel.desktop"
        return panels.contains { FileManager.default.fileExists(atPath: $0 + panel) }
    }
}
