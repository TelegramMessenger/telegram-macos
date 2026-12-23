import Foundation
import PlatformServices

public enum WindowsTaskbarFlash: Equatable {
    case times(Int)
    case untilForeground

    static let brief = WindowsTaskbarFlash.times(3)
}

public protocol WindowsApplicationHost: DesktopApplicationHost {
    func run(_ application: WindowsApplication)
    func activate(force: Bool) -> Bool
    func flashTaskbar(_ flash: WindowsTaskbarFlash)
    func keepDisplayAwake(reason: String) -> PlatformObservation?
}

public final class WindowsApplication: DesktopApplication {
    private let host: WindowsApplicationHost
    private var attentionRequests = 0

    public init(host: WindowsApplicationHost, center: NotificationCenter = .default) {
        self.host = host
        super.init(host: host, center: center, name: "PlatformWindows")
    }

    public func sessionWillEnd() { terminate() }

    public override func runLoop() { host.run(self) }
    public override func bringToFront(force: Bool) {
        if !host.activate(force: force) { host.flashTaskbar(.brief) }
    }
    @discardableResult public override func requestUserAttention(_ request: PlatformAttentionRequest) -> Int {
        guard !isActive else { return 0 }
        host.flashTaskbar(request == .critical ? .untilForeground : .brief)
        attentionRequests += 1
        return attentionRequests
    }
    public override func keepDisplayAwake(reason: String) -> PlatformObservation? { host.keepDisplayAwake(reason: reason) }
}
