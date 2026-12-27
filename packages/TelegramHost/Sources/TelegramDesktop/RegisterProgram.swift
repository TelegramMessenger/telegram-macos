import Foundation
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformServices
import PlatformWindows
#endif

func registerProgram(in folder: URL) {
    #if os(Linux)
    guard let launcher else { return }
    DesktopLinkHandler(executable: launcher).registerUnlessTaken(scheme: "tg", installedEntry: "telegram.desktop")
    DesktopShareEntry(executable: launcher, icon: Bundle.main.path(forResource: "Logo_64", ofType: "png"), marker: folder.appendingPathComponent("share-entry-written").path).writeOnce()
    #elseif os(Windows)
    Platform.current.workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
    guard let program = Bundle.main.executablePath else { return }
    WindowsSendTo(folder: WindowsSendTo.folder(), program: program, marker: folder.appendingPathComponent("send-to-written").path).installOnce()
    #endif
}
