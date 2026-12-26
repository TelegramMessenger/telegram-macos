import Foundation
import PlatformServices

public enum WindowsTaskbarFlash: Equatable {
    case times(Int)
    case untilForeground

    static let brief = WindowsTaskbarFlash.times(3)
}

public protocol WindowsApplicationHost: DesktopApplicationHost {
    func run(_ application: WindowsApplication)
    @discardableResult func setEnabled(_ enabled: Bool, for window: AnyObject) -> Bool
    func focus(_ window: AnyObject)
    func lastUsed(of windows: [AnyObject]) -> AnyObject?
    func activate(force: Bool) -> Bool
    func flashTaskbar(_ flash: WindowsTaskbarFlash)
}

public final class WindowsApplication: DesktopApplication, PlatformApplication {
    var program: String?
    var start: (String, [String]) throws -> WindowsRestart = { program, arguments in
#if os(Windows)
        try WindowsRestart(program: program, programArguments: arguments)
#else
        throw CocoaError(.featureUnsupported)
#endif
    }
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

    public override func modalSession(for window: AnyObject) -> (step: () -> Void, end: () -> Void) {
        let wasDisabled = host.setEnabled(true, for: window)
        host.focus(window)
        var disabled: [AnyObject] = []
        var wasInFront = host.windowState(window).isKey
        let observation = host.observeWindow(window, events: [.focus]) { [host] _ in
            let state = host.windowState(window)
            if state.isOrderedIn { wasInFront = state.isKey }
        }
        return ({ [self] in
            disabled += host.windows.filter { $0 !== window && host.setEnabled(false, for: $0) }
            if let key = nativeKeyWindow, key !== window { host.focus(window) }
        }, { [self] in
            observation.cancel()
            disabled.forEach { host.setEnabled(true, for: $0) }
            if wasDisabled { host.setEnabled(false, for: window) }
            let state = host.windowState(window)
            let lostFocus = wasInFront && !state.isOrderedIn && nativeKeyWindow == nil
            if !isTerminating, state.isKey || lostFocus { returnFocus(to: disabled) }
        })
    }

    private func returnFocus(to windows: [AnyObject]) {
        let visible = windows.filter {
            let state = host.windowState($0)
            return state.isOrderedIn && !state.isMinimized
        }
        if let window = host.lastUsed(of: visible) { host.focus(window) }
    }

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

    private(set) var restart: WindowsRestart?

    public override func relaunchAfterExit() throws {
        guard restart?.isWaiting != true else { return }
        restart = nil
        var isDirectory: ObjCBool = false
        guard let program, !program.isEmpty, FileManager.default.fileExists(atPath: program, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw CocoaError(.executableNotLoadable)
        }
        restart = try start(program, restartArguments)
    }
}
