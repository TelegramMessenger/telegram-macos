import Foundation
import TelegramStart
#if os(Linux)
import LinuxPortal
#elseif os(Windows)
import LoomDesktop
#endif

let launcher: String? = Bundle.main.executablePath.map { program in
    let script = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("Telegram").path
    return FileManager.default.isExecutableFile(atPath: script) ? script : program
}

private let autostartEntry = "org.telegram.Autostart"

func registerAutostart() {
    #if os(Linux)
    guard let launcher, ProcessInfo.processInfo.environment["SNAP"]?.isEmpty != false, !FileManager.default.fileExists(atPath: "/.flatpak-info") else { return }
    let autostart = { (on: Bool?) in HostDesktopEntries.autostart(executable: launcher, file: autostartEntry + ".desktop", title: "Telegram", on: on) }
    StartServices.autostart = ({ autostart(nil) }, { _ = autostart($0) })
    #elseif os(Windows)
    guard let launcher else { return }
    let autostart = { (on: Bool?) in HostDesktopEntries.autostart(executable: launcher, file: autostartEntry, title: "Telegram", on: on) }
    StartServices.autostart = ({ autostart(nil) }, { _ = autostart($0) })
    #endif
}
