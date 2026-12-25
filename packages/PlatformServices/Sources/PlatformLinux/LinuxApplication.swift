import Foundation
import PlatformServices

public protocol LinuxApplicationHost: DesktopApplicationHost {
    func run(_ application: LinuxApplication)
    func activate(force: Bool)
    func requestAttention(critical: Bool) -> Int
}

public final class LinuxApplication: DesktopApplication, PlatformApplication, PlatformWindowListing {
    private let host: LinuxApplicationHost
    private let launcher: LinuxLauncherBadge?
    private let displayAwake: PortalDisplayAwake?
    private let windowNumberAt: ((CGPoint, Int) -> Int)?

    public init(host: LinuxApplicationHost, center: NotificationCenter = .default, launcher: LinuxLauncherBadge? = nil,
                displayAwake: PortalDisplayAwake? = nil, windowNumberAt: ((CGPoint, Int) -> Int)? = nil) {
        self.host = host
        self.launcher = launcher
        self.displayAwake = displayAwake
        self.windowNumberAt = windowNumberAt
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

    public var windows: [AnyObject] { host.windows }
    public var hasModalWindow: Bool { false }

    public func window(number: Int) -> PlatformWindow? {
        host.windows.compactMap { $0 as? PlatformWindow }.first { $0.windowNumber == number }
    }

    public func windowNumber(at screenPoint: CGPoint, below number: Int) -> Int {
        windowNumberAt?(screenPoint, number) ?? Platform.current.screens.windowNumber(at: screenPoint, below: number)
    }

    public func windows(above window: PlatformWindow) -> [PlatformWindow] { [] }

    public func receiver(at screenPoint: CGPoint, below window: PlatformWindow) -> PlatformWindow? {
        var number = window.windowNumber
        for _ in 0 ..< 8 {
            number = windowNumber(at: screenPoint, below: number)
            guard number > 0, let found = self.window(number: number) else { return nil }
            let state = host.windowState(found)
            if found !== window && state.isOrderedIn && !state.isMinimized {
                return found
            }
        }
        return nil
    }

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
        let files = FileManager.default
        guard !files.fileExists(atPath: flatpakInfo) else { throw CocoaError(.featureUnsupported) }
        var ends: [Int32] = [-1, -1]
        guard let program, files.isExecutableFile(atPath: program),
              socketpair(AF_UNIX, streamSocket, 0, &ends) == 0 else { throw CocoaError(.executableNotLoadable) }
        let process = Process(), exit = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "read -r line; exec \"$1\" </dev/null", "telegram-restart", program]
        process.standardInput = FileHandle(fileDescriptor: ends[0], closeOnDealloc: true)
        restart = (try start(process), exit)
    }
    #endif
}
