import Foundation
import IsolatedProcess
import LoomAppsCore
import LoomCompilerXPC
import LoomTelegramAPI
import LoomUI
import PlatformServices

final class WindowlessLoomAppHostSurface: LoomAppHostSurface {
    private weak var host: LoomAppHost?
    let contentBoundsSize: CGSize? = nil
    let isContained = true

    func attach(_ host: LoomAppHost) { self.host = host }
    func openWindow(title: String, size: CGSize, minSize: CGSize, dark: Bool) {}
    func setApplicationIcon(_ data: Data, expectedWidth: Int, expectedHeight: Int) {}
    func applyAppearance(dark: Bool) {}
    func show(_ view: any LoomPageView) {}
    func showNotice(_ view: any LoomPageView) {}

    func terminate() {
        host?.willTerminate()
        IsolatedProgram.exit(0)
    }
}

public extension LoomAppHost {
    static func main() {
        #if os(Linux)
        _ = LoomPluginLibraries.declarations()
        _ = LoomPluginLibraries.plugin
        _ = TelegramReadLibrary.declaration
        _ = TimeZone.current
        #endif
        guard let entered = IsolatedProgram.enter(),
              let channel = LoomAppChannel(duplicatingRead: entered.input, write: entered.output, label: "loomapps.host") else { exit(70) }
        Platform.install(Platform.headless())
        let (headless, surface, run): (Bool, LoomAppHostSurface, () -> Void) = {
            #if os(Windows)
            if entered.showsWindow {
                #if LOOM_APP_WINDOW
                let window = WindowsLoomAppWindow()
                channel.onDelivery = WindowsLoomAppWindow.wake
                return (false, window, window.run)
                #else
                IsolatedProgram.exit(69)
                #endif
            }
            #endif
            return (true, WindowlessLoomAppHostSurface(), {
                while true { _ = RunLoop.main.run(mode: .default, before: .distantFuture) }
            })
        }()
        let host = LoomAppHost(channel: channel, headless: headless, surface: surface)
        host.didFinishLaunching()
        withExtendedLifetime(host) { run() }
    }
}
