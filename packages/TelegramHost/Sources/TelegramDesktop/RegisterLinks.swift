import Foundation
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformServices
#endif

func registerLinks() {
    #if os(Linux)
    guard let launcher else { return }
    DesktopLinkHandler(executable: launcher).registerUnlessTaken(scheme: "tg", installedEntry: "telegram.desktop")
    #elseif os(Windows)
    Platform.current.workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
    #endif
}
