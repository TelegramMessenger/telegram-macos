import Foundation

public protocol PlatformServicing: AnyObject {
    var workspace: PlatformWorkspace { get }
    var accessibility: PlatformAccessibility { get }
    var pasteboard: PlatformPasteboard { get }
    var screens: PlatformScreens { get }
    var cursor: PlatformCursor { get }
    var haptics: PlatformHaptics { get }
    var sounds: PlatformSounds { get }
    var notifications: PlatformNotifications { get }
    var filePanels: PlatformFilePanels { get }
    var sharing: PlatformSharing { get }
    var mediaControls: PlatformMediaControls { get }
    var location: PlatformLocation { get }
    var capturePermissions: PlatformCapturePermissions { get }
    var application: PlatformApplication { get }
    var input: PlatformInput { get }
    var glass: PlatformGlassFactory { get }
    func pasteboard(named name: String) -> PlatformPasteboard
}

public protocol PlatformServicesProvider: AnyObject {
    static func makePlatformServices() -> PlatformServicing
}

public enum Platform {
    public static let providerClassNames = ["TGPlatformMac"]

    public static let accessibilityTreeChanged = Notification.Name("NativeAccessibilityDidChange")
    public static var accessibilityTreeEnabled = true {
        didSet {
            if oldValue != accessibilityTreeEnabled { NotificationCenter.default.post(name: accessibilityTreeChanged, object: nil) }
        }
    }
    private static let lock = NSLock()
    private static var installed: PlatformServicing?

    public static var current: PlatformServicing {
        lock.withLock {
            if let installed { return installed }
            let provider = providerClassNames.lazy.compactMap { NSClassFromString($0) as? PlatformServicesProvider.Type }.first
            let found = provider?.makePlatformServices() ?? HeadlessPlatform()
            installed = found
            return found
        }
    }

    public static func headless(windows: HeadlessWindows) -> PlatformServicing {
        HeadlessPlatform(windows: windows)
    }

    public static func install(_ services: PlatformServicing) {
        lock.withLock { installed = services }
    }
}

public protocol PlatformObservation: AnyObject {
    func cancel()
}

public final class PlatformBlockObservation: PlatformObservation {
    private let lock = NSLock()
    private var onCancel: (() -> Void)?

    public init(_ onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
    }

    deinit { cancel() }
    public func cancel() {
        lock.withLock {
            defer { onCancel = nil }
            return onCancel
        }?()
    }
}
