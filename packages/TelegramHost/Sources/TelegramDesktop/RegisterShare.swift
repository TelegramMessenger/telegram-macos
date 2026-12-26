import Foundation
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

func registerShare(in folder: URL) {
    guard let program = Bundle.main.executablePath else { return }
    #if os(Windows)
    WindowsSendTo(folder: WindowsSendTo.folder(), program: program, marker: folder.appendingPathComponent("send-to-written").path).installOnce()
    #elseif os(Linux)
    let script = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("Telegram").path
    let icon = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("Logo_64.png").path
    DesktopShareEntry(executable: FileManager.default.isExecutableFile(atPath: script) ? script : program,
                      icon: FileManager.default.fileExists(atPath: icon) ? icon : nil, marker: folder.appendingPathComponent("share-entry-written").path).writeOnce()
    #endif
}
