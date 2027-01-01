import Foundation
import LoomAppsCore
import LoomUI
import PlatformMac
import PlatformServices

final class MacLoomAppSurface: LoomAppHostSurface {
    let native = MacLoomAppHostSurface()

    var contentBoundsSize: CGSize? { native.contentBoundsSize }
    var isContained: Bool { ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil }

    func attach(_ host: LoomAppHost) {
        native.onFinishLaunching = { [weak host] in
            host?.didFinishLaunching()
        }
        native.shouldTerminateAfterLastWindowClosed = { [weak host] in
            !(host?.headless ?? false)
        }
        native.onWillTerminate = { [weak host] in
            host?.willTerminate()
        }
        native.onWindowWillClose = { [weak host] in
            host?.windowWillClose()
        }
    }

    func openWindow(title: String, size: CGSize, minSize: CGSize, dark: Bool) {
        native.openWindow(title: title, size: size, minSize: minSize, dark: dark)
    }

    func setApplicationIcon(_ data: Data, expectedWidth: Int, expectedHeight: Int) {
        native.setApplicationIcon(data, expectedWidth: expectedWidth, expectedHeight: expectedHeight)
    }

    func applyAppearance(dark: Bool) { native.applyAppearance(dark: dark) }

    func show(_ view: any LoomPageView) { native.window?.contentView = view }

    func showNotice(_ view: any LoomPageView) {
        if let content = native.window?.contentView {
            content.addSubview(view)
        }
    }

    func terminate() { Platform.current.application.terminate() }
}

public extension LoomAppHost {
    static func main(arguments: [String] = CommandLine.arguments) {
        let (channel, inherited) = Platform.makeStandardIOChannel(orExitWith: 70) { input, output in
            LoomAppChannel(duplicatingRead: input, write: output, label: "loomapps.host")
        }
        let headless = arguments.contains("--headless")
        let surface = MacLoomAppSurface()
        let host = LoomAppHost(channel: channel, headless: headless, surface: surface, inheritedFiles: inherited)
        MacPlatform.install()
        let application = Platform.current.application
        application.setActivationPolicy(headless ? .prohibited : .regular)
        application.delegate = surface.native
        withExtendedLifetime(host) {
            application.run()
        }
    }
}

extension LoomAppHost {
    convenience init(channel: LoomAppChannel, headless: Bool) {
        self.init(channel: channel, headless: headless, surface: MacLoomAppSurface())
    }

    private var native: MacLoomAppHostSurface? { (surface as? MacLoomAppSurface)?.native }

    func makeMenu() -> AnyObject? { native?.makeMenu(title: title) }

    var shouldTerminateAfterLastWindowClosed: Bool { native?.shouldTerminateAfterLastWindowClosed?() ?? false }
}
