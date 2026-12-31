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
}

public final class WindowsApplication: DesktopApplication, PlatformApplication {
    var program: String?
    var start = WindowsRestart.start
    private let host: WindowsApplicationHost
    private let displayAwake: WindowsDisplayAwake?
    private var attentionRequests = 0

    public init(host: WindowsApplicationHost, center: NotificationCenter = .default, displayAwake: WindowsDisplayAwake? = .system) {
        self.program = WindowsRestart.currentProgram()
        self.host = host
        self.displayAwake = displayAwake
        super.init(host: host, center: center, eventPrefix: "PlatformWindows")
    }

    public override func runLoop() { host.run(self) }
    public func sessionWillEnd() { terminate() }

    public func activate(ignoringOtherApps: Bool) { bringToFront(force: ignoringOtherApps) }
    public func activateCooperatively() { bringToFront(force: false) }
    private func bringToFront(force: Bool) {
        if !host.activate(force: force) { host.flashTaskbar(.brief) }
    }
    @discardableResult public func requestUserAttention(_ request: PlatformAttentionRequest) -> Int {
        guard !isActive else { return 0 }
        host.flashTaskbar(request == .critical ? .untilForeground : .brief)
        attentionRequests += 1
        return attentionRequests
    }
    public func keepDisplayAwake(reason: String) -> PlatformObservation? { displayAwake?.request(reason: reason) }

    private(set) var restart: (() -> Bool)?

    public override func relaunchAfterExit() throws {
        guard restart?() != true else { return }
        restart = nil
        var isDirectory: ObjCBool = false
        guard let program, !program.isEmpty, FileManager.default.fileExists(atPath: program, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw CocoaError(.executableNotLoadable)
        }
        restart = try start(program, restartArguments)
    }
}
