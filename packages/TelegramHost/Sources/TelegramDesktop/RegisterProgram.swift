import Foundation
#if os(Linux)
import LinuxPortal
import PlatformServices
#elseif os(Windows)
import LoomDesktop
import PlatformServices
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
    guard let program = Bundle.main.executablePath else { return }
    HostDesktopEntries.register(executable: program, scheme: "tg", handlerFile: "org.telegram.LinkHandler.tg", handlerTitle: "Telegram", shareFile: "Telegram.lnk",
                                shareTitle: "Send the files to Telegram", shareOption: PlatformShareEntry.option, shareMarker: folder.appendingPathComponent("send-to-written").path)
    #endif
}
