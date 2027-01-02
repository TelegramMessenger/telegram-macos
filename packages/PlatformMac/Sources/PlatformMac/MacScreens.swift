import AppKit
import PlatformServices

public extension PlatformScreen {
    var nativeScreen: NSScreen? { MacScreens.screen(for: self) }
}

final class MacScreens: PlatformScreens, PlatformWindowInspecting {
    var main: PlatformScreen? { NSScreen.main.map(MacScreens.describe) }
    var all: [PlatformScreen] { NSScreen.screens.map(MacScreens.describe) }

    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation {
        NotificationCenter.default.observe([NSApplication.didChangeScreenParametersNotification, NSScreen.colorSpaceDidChangeNotification], handler)
    }

    var captureAvailable: Bool {
        guard #available(macOS 13.0, *) else { return false }
        _ = CGDisplayStream(dispatchQueueDisplay: CGMainDisplayID(), outputWidth: 1, outputHeight: 1, pixelFormat: Int32(kCVPixelFormatType_32BGRA), properties: nil, queue: .main, handler: { _, _, _, _ in })
        return true
    }

    func requestCaptureAccess() -> Bool {
        guard #available(macOS 11.0, *) else { return false }
        return CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
    }

    var showsCaptureIndicator: Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return windows.contains { $0[kCGWindowOwnerName as String] as? String == "Window Server" && $0[kCGWindowName as String] as? String == "StatusIndicator" }
    }

    func inspectWindow(number: Int) -> PlatformWindowInfo? {
        guard number > 0, let id = CGWindowID(exactly: number),
              let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first,
              let layer = info[kCGWindowLayer as String] as? Int, let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
        let title = info[kCGWindowName as String] as? String
        let frame = PlatformScreen.logicalFrame(left: rect.minX, bottom: rect.maxY, width: rect.width, height: rect.height, topY: primary?.frame.height ?? 0)
        return PlatformWindowInfo(processIdentifier: pid, layer: layer, ownerName: info[kCGWindowOwnerName as String] as? String,
                                  title: title.flatMap { $0.isEmpty ? nil : $0 }, frame: frame)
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
                              maximumPotentialExtendedDynamicRangeColorComponentValue: headroom, colorSpace: screen.colorSpace?.cgColorSpace.flatMap(PlatformColorSpace.init))
    }

    static func screen(for value: PlatformScreen) -> NSScreen? {
        return NSScreen.screens.first(where: { displayID(of: $0) == value.displayID && $0.frame == value.frame })
    }
}
