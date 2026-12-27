import Foundation
#if os(Linux)
import PlatformLinux
import TelegramStart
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
    #endif
}
