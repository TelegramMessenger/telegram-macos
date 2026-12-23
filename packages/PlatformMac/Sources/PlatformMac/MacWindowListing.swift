import AppKit
import PlatformServices

extension MacApplication: PlatformWindowListing {
    var windows: [AnyObject] { NSApp?.windows ?? [] }
    var hasModalWindow: Bool { NSApp?.modalWindow != nil }

    func window(number: Int) -> PlatformWindow? { NSApp?.window(withWindowNumber: number) }

    func windowNumber(at screenPoint: CGPoint, below number: Int) -> Int {
        NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: number)
    }

    func windows(above window: PlatformWindow) -> [PlatformWindow] {
        guard let window = window as? NSWindow, let app = NSApp else { return [] }
        return app.windows.filter { $0 !== window && $0.isVisible && $0.level.rawValue > window.level.rawValue }
    }

    func receiver(at screenPoint: CGPoint, below window: PlatformWindow) -> PlatformWindow? {
        var number = window.windowNumber
        for _ in 0 ..< 8 {
            number = windowNumber(at: screenPoint, below: number)
            guard number > 0, let found = NSApp?.window(withWindowNumber: number) else { return nil }
            if found !== window, found.isVisible, !found.ignoresMouseEvents { return found }
        }
        return nil
    }
}
