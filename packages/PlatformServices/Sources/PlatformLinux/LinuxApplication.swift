import Foundation
import PlatformServices

public protocol LinuxApplicationHost: DesktopApplicationHost {
    func run(_ application: LinuxApplication)
    func activate(force: Bool)
    func requestAttention(critical: Bool) -> Int
}

public final class LinuxApplication: DesktopApplication, PlatformApplication {
    private let host: LinuxApplicationHost
    private let launcher: LinuxLauncherBadge?
    private let displayAwake: PortalDisplayAwake?

    public init(host: LinuxApplicationHost, center: NotificationCenter = .default, launcher: LinuxLauncherBadge? = nil, displayAwake: PortalDisplayAwake? = nil) {
        self.host = host
        self.launcher = launcher
        self.displayAwake = displayAwake
        super.init(host: host, center: center, eventPrefix: "PlatformLinux")
        badgeDidChange()
    }

    public override func runLoop() { host.run(self) }
    public override func didRun() { launcher?.update(nil) }
    public override func badgeDidChange() { launcher?.update(host.badge) }

    public func activate(ignoringOtherApps: Bool) { host.activate(force: ignoringOtherApps) }
    public func activateCooperatively() { host.activate(force: false) }
    @discardableResult public func requestUserAttention(_ request: PlatformAttentionRequest) -> Int {
        host.requestAttention(critical: request == .critical)
    }
    public func keepDisplayAwake(reason: String) -> PlatformObservation? { displayAwake?.request(reason: reason) }
}
