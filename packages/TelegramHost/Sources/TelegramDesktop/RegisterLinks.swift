import Foundation
#if os(Linux)
import PlatformLinux
#endif

func registerLinks() {
    #if os(Linux)
    guard let program = Bundle.main.executablePath else { return }
    let script = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("Telegram").path
    DesktopLinkHandler(executable: FileManager.default.isExecutableFile(atPath: script) ? script : program).registerUnlessTaken(scheme: "tg", installedEntry: "telegram.desktop")
    #endif
}
