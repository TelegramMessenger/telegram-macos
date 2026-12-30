import Foundation
import TelegramStart
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

let launcher: String? = Bundle.main.executablePath.map { program in
    let script = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("Telegram").path
    return FileManager.default.isExecutableFile(atPath: script) ? script : program
}

func registerAutostart() {
    #if os(Linux)
    guard let launcher, ProcessInfo.processInfo.environment["SNAP"]?.isEmpty != false, !FileManager.default.fileExists(atPath: "/.flatpak-info") else { return }
    let autostart = DesktopAutostart(executable: launcher)
    StartServices.autostart = ({ autostart.isOn }, autostart.set)
    #elseif os(Windows)
    guard let launcher, let autostart = WindowsAutostart(executable: launcher) else { return }
    StartServices.autostart = ({ autostart.isOn }, autostart.set)
    #endif
}
