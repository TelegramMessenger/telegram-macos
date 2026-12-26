import Foundation
import PlatformServices

public struct WindowsProcessRecord: Equatable {
    public var startTime: UInt64
    public var displayName: String?
    public var appUserModelID: String?

    public init(startTime: UInt64, displayName: String? = nil, appUserModelID: String? = nil) {
        self.startTime = startTime
        self.displayName = displayName
        self.appUserModelID = appUserModelID
    }
}

public struct WindowsWindowRecord: Equatable {
    public var handle: UInt
    public var processIdentifier: Int32
    public var appUserModelID: String?
    public var displayName: String?
    public var isEnabled: Bool
    public var isVisible: Bool
    public var isCloaked: Bool
    public var isToolWindow: Bool
    public var isTopLevel: Bool
    public var isMinimized: Bool
    public var isLastActive: Bool

    public init(
        handle: UInt,
        processIdentifier: Int32,
        appUserModelID: String? = nil,
        displayName: String? = nil,
        isEnabled: Bool = true,
        isVisible: Bool = true,
        isCloaked: Bool = false,
        isToolWindow: Bool = false,
        isTopLevel: Bool = true,
        isMinimized: Bool = false,
        isLastActive: Bool = false
    ) {
        self.handle = handle
        self.processIdentifier = processIdentifier
        self.appUserModelID = appUserModelID
        self.displayName = displayName
        self.isEnabled = isEnabled
        self.isVisible = isVisible
        self.isCloaked = isCloaked
        self.isToolWindow = isToolWindow
        self.isTopLevel = isTopLevel
        self.isMinimized = isMinimized
        self.isLastActive = isLastActive
    }

    var canReceiveActivation: Bool {
        handle != 0 && processIdentifier > 0 && isEnabled && isVisible && !isCloaked && !isToolWindow && isTopLevel
    }
}

public protocol WindowsProcessShell: AnyObject {
    var currentProcessIdentifier: Int32 { get }
    func process(_ processIdentifier: Int32) -> WindowsProcessRecord?
    func foregroundWindow() -> WindowsWindowRecord?
    func windows(of processIdentifier: Int32) -> [WindowsWindowRecord]
    func restore(_ handle: UInt) -> Bool
    func focus(_ handle: UInt) -> Bool
}

enum WindowsRunningApplication {
    static func make(processIdentifier: Int32, shell: WindowsProcessShell, foreground: WindowsWindowRecord? = nil) -> PlatformRunningApplication? {
        guard let (_, live) = DesktopRunningApplication.process(processIdentifier, read: shell.process, startTime: \.startTime) else { return nil }
        if let foreground, foreground.processIdentifier != processIdentifier || foreground.handle == 0 { return nil }
        return DesktopRunningApplication(pid: processIdentifier, currentPID: { shell.currentProcessIdentifier }, live: { live() != nil }, name: {
            if let name = foreground?.displayName, !name.isEmpty { return name }
            return live()?.displayName
        }, identifier: {
            if let identifier = foreground?.appUserModelID, !identifier.isEmpty { return identifier }
            return live()?.appUserModelID
        }, activation: {
            guard let window = activationWindow(processIdentifier, shell, foreground) else { return nil }
            return {
                if window.isMinimized, !shell.restore(window.handle) { return }
                _ = shell.focus(window.handle)
            }
        })
    }

    private static func activationWindow(_ processIdentifier: Int32, _ shell: WindowsProcessShell, _ foreground: WindowsWindowRecord?) -> WindowsWindowRecord? {
        let candidates = shell.windows(of: processIdentifier).filter(\.canReceiveActivation)
        if let foreground, let match = candidates.first(where: { $0.handle == foreground.handle && !$0.isMinimized }) {
            return match
        }
        let ready = candidates.filter { !$0.isMinimized }
        let pool = ready.isEmpty ? candidates : ready
        if let active = pool.first(where: \.isLastActive) { return active }
        return pool.first
    }
}
