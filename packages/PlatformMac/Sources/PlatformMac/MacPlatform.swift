import AppKit
@_exported import PlatformServices

@objc(TGPlatformMac)
public final class MacPlatform: NSObject, PlatformServicing, PlatformServicesProvider {
    public let workspace: PlatformWorkspace
    public let accessibility: PlatformAccessibility
    public var pasteboard: PlatformPasteboard { MacPasteboard.general }
    public let screens: PlatformScreens
    public let cursor: PlatformCursor
    public let haptics: PlatformHaptics
    public let sounds: PlatformSounds
    public let notifications: PlatformNotifications
    public let filePanels: PlatformFilePanels
    public let sharing: PlatformSharing
    public let mediaControls: PlatformMediaControls
    public let location: PlatformLocation = MacLocation()
    public let capturePermissions: PlatformCapturePermissions = MacCapturePermissions()
    public let application: PlatformApplication
    public let input: PlatformInput
    public let glass: PlatformGlassFactory = MacGlassFactory()

    public override init() {
        let workspace = MacWorkspace()
        let feedback = MacFeedback()
        let application = MacApplication()
        self.workspace = workspace
        self.accessibility = workspace
        self.screens = MacScreens()
        self.cursor = feedback
        self.haptics = feedback
        self.sounds = feedback
        self.notifications = MacNotifications()
        self.filePanels = MacFilePanels()
        self.sharing = MacSharing()
        self.mediaControls = MacMediaControls()
        self.application = application
        self.input = application
        super.init()
    }

    public func pasteboard(named name: String) -> PlatformPasteboard {
        return MacPasteboard(NSPasteboard(name: NSPasteboard.Name(name)))
    }

    public static func makePlatformServices() -> PlatformServicing {
        return MacPlatform()
    }

    public static func install() {
        Platform.install(MacPlatform())
    }
}

extension NotificationCenter {
    func observe(_ names: [Notification.Name], _ handler: @escaping () -> Void) -> PlatformObservation {
        let tokens = names.map { addObserver(forName: $0, object: nil, queue: nil) { _ in handler() } }
        return PlatformBlockObservation { tokens.forEach(self.removeObserver) }
    }
}
