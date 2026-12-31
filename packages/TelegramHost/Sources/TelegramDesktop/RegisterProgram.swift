import Foundation
#if os(Linux)
import LinuxPortal
import PlatformServices
#elseif os(Windows)
import PlatformServices
import PlatformWindows
#endif

func registerProgram(in folder: URL) {
    #if os(Linux)
    guard let launcher else { return }
    let scheme = "tg"
    HostDesktopEntries.register(executable: launcher, scheme: scheme, handlerFile: "org.telegram.LinkHandler.\(scheme).desktop", installedFile: "telegram.desktop",
                                handlerTitle: "Telegram", shareFile: "org.telegram.ShareFiles.desktop", shareTitle: "Send files with Telegram",
                                shareOption: PlatformShareEntry.option, shareMarker: folder.appendingPathComponent("share-entry-written").path,
                                shareIcon: Bundle.main.path(forResource: "Logo_64", ofType: "png"))
    #elseif os(Windows)
    Platform.current.workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
    guard let program = Bundle.main.executablePath else { return }
    WindowsSendTo(folder: WindowsSendTo.folder(), program: program, marker: folder.appendingPathComponent("send-to-written").path).installOnce()
    #endif
}
