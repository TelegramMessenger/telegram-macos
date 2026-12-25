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
    func show(_ view: LoomView) {}
    func showNotice(_ view: LoomView) {}

    func terminate() {
        host?.willTerminate()
        IsolatedProgram.exit(0)
    }
}

#if os(Linux)
private extension LoomAppHost {
    static func prepare() {
        _ = LoomPluginLibraries.declarations()
        _ = LoomPluginLibraries.plugin
        _ = TelegramReadLibrary.declaration
        _ = TimeZone.current
    }
}
#endif

public extension LoomAppHost {
    static func main() {
        #if os(Linux)
        prepare()
        #endif
        let entered = IsolatedProgram.enter()
        #if os(Windows)
        let showsWindow = entered?.showsWindow == true
        #else
        let showsWindow = false
        #endif
        guard let input = entered?.input, let output = entered?.output,
              let channel = LoomAppChannel(duplicatingRead: input, write: output, label: "loomapps.host") else { exit(70) }
        Platform.install(Platform.headless())
        guard showsWindow else {
            let host = LoomAppHost(channel: channel, headless: true, surface: WindowlessLoomAppHostSurface())
            host.didFinishLaunching()
            withExtendedLifetime(host) {
                while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
            }
            return
        }
        #if LOOM_APP_WINDOW
        let window = WindowsLoomAppWindow()
        channel.onDelivery = WindowsLoomAppWindow.wake
        let host = LoomAppHost(channel: channel, headless: false, surface: window)
        host.didFinishLaunching()
        withExtendedLifetime(host) { window.run() }
        #else
        IsolatedProgram.exit(69)
        #endif
    }
}
