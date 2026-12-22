import AppKit
import PlatformServices

public extension PlatformScreen {
    var colorSpace: CGColorSpace? {
        colorProfile.flatMap { CGColorSpace(iccData: $0 as CFData) } ?? nativeScreen?.colorSpace?.cgColorSpace
    }

    var nativeScreen: NSScreen? { MacScreens.screen(for: self) }
}

final class MacScreens: PlatformScreens {
    var main: PlatformScreen? {
        return NSScreen.main.map(MacScreens.describe)
    }

    var all: [PlatformScreen] {
        return NSScreen.screens.map(MacScreens.describe)
    }

    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation {
        NotificationCenter.default.observe([NSApplication.didChangeScreenParametersNotification, NSScreen.colorSpaceDidChangeNotification], handler)
    }

    static func displayID(of screen: NSScreen) -> UInt32? {
        return (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    static func describe(_ screen: NSScreen) -> PlatformScreen {
        var insets = PlatformEdgeInsets.zero
        var framesPerSecond = 60
        if #available(macOS 12.0, *) {
            let safe = screen.safeAreaInsets
            insets = PlatformEdgeInsets(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right)
            framesPerSecond = screen.maximumFramesPerSecond
        }
        var headroom: CGFloat = 1
        if #available(macOS 10.15, *) {
            headroom = screen.maximumPotentialExtendedDynamicRangeColorComponentValue
        }
        return PlatformScreen(displayID: displayID(of: screen), frame: screen.frame, visibleFrame: screen.visibleFrame,
                              backingScaleFactor: screen.backingScaleFactor, safeAreaInsets: insets, maximumFramesPerSecond: framesPerSecond,
                              maximumPotentialExtendedDynamicRangeColorComponentValue: headroom, colorProfile: screen.colorSpace?.iccProfileData)
    }

    static func screen(for value: PlatformScreen) -> NSScreen? {
        return NSScreen.screens.first(where: { displayID(of: $0) == value.displayID && $0.frame == value.frame })
    }
}
