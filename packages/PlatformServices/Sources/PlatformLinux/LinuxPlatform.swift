import Foundation
import PlatformServices

/// Linux services over the desktop portals. Everything without a Linux provider yet comes from `base`.
public final class LinuxPlatform: PlatformServicing {
    public let filePanels: PlatformFilePanels
    private let base: PlatformServicing

    public init(base: PlatformServicing, filePanels: PlatformFilePanels) {
        self.base = base
        self.filePanels = filePanels
    }

    public var workspace: PlatformWorkspace { base.workspace }
    public var accessibility: PlatformAccessibility { base.accessibility }
    public var pasteboard: PlatformPasteboard { base.pasteboard }
    public var screens: PlatformScreens { base.screens }
    public var cursor: PlatformCursor { base.cursor }
    public var haptics: PlatformHaptics { base.haptics }
    public var sounds: PlatformSounds { base.sounds }
    public var notifications: PlatformNotifications { base.notifications }
    public var sharing: PlatformSharing { base.sharing }
    public var application: PlatformApplication { base.application }
    public var input: PlatformInput { base.input }
    public var glass: PlatformGlassFactory { base.glass }
    public func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
}
