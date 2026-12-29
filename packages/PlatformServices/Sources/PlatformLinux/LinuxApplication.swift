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
    }

    public override func runLoop() {
        #if os(Linux)
        LinuxEndSignals.follow { [weak self] in self?.terminate() }
        #endif
        badgeDidChange()
        host.run(self)
    }

    public override func didRun() { launcher?.update(nil) }
    public override func badgeDidChange() { launcher?.update(host.badge) }

    public func activate(ignoringOtherApps: Bool) { host.activate(force: ignoringOtherApps) }
    public func activateCooperatively() { host.activate(force: false) }
    @discardableResult public func requestUserAttention(_ request: PlatformAttentionRequest) -> Int {
        host.requestAttention(critical: request == .critical)
    }
    public func keepDisplayAwake(reason: String) -> PlatformObservation? { displayAwake?.request(reason: reason) }
    public var canChangeIcon: Bool { ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"]?.isEmpty != false }

    #if os(Linux)
    var flatpakInfo = "/.flatpak-info"
    var program = Bundle.main.executableURL?.path
    var start: (Process) throws -> () -> Bool = { process in
        try process.run()
        return { process.isRunning }
    }
    private(set) var restart: (isWaiting: () -> Bool, exit: FileHandle)?

    public override func relaunchAfterExit() throws {
        guard restart?.isWaiting() != true else { return }
        guard !FileManager.default.fileExists(atPath: flatpakInfo) else { throw CocoaError(.featureUnsupported) }
        var ends: [Int32] = [-1, -1]
        guard let program, LinuxPrograms.isExecutableFile(program),
              socketpair(AF_UNIX, streamSocket, 0, &ends) == 0 else { throw CocoaError(.executableNotLoadable) }
        let process = Process(), exit = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "read -r line; exec \"$@\" </dev/null", "telegram-restart", program] + restartArguments
        process.standardInput = FileHandle(fileDescriptor: ends[0], closeOnDealloc: true)
        restart = (try start(process), exit)
    }
    #endif
}
