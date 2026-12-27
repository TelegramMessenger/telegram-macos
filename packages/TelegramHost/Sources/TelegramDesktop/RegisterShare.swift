import Foundation
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

func registerShare(in folder: URL) {
    #if os(Windows)
    guard let program = Bundle.main.executablePath else { return }
    WindowsSendTo(folder: WindowsSendTo.folder(), program: program, marker: folder.appendingPathComponent("send-to-written").path).installOnce()
    #elseif os(Linux)
    guard let launcher else { return }
    DesktopShareEntry(executable: launcher, icon: Bundle.main.path(forResource: "Logo_64", ofType: "png"), marker: folder.appendingPathComponent("share-entry-written").path).writeOnce()
    #endif
}
