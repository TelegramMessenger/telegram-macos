#if os(macOS)
import AppKit
import LoomAppKit

func makeWindow() -> Window {
    let window = Window(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
    return window
}
#else
import Foundation
import LoomSignalBridge
import PlatformServices

private let windows: HeadlessWindows = {
    let windows = HeadlessWindows()
    Platform.install(Platform.headless(windows: windows))
    return windows
}()

private final class TestWindow: PortableWindow {
    override func willClose() {
        super.willClose()
        windows.send(.close, to: self)
    }
}

func makeWindow() -> PortableWindow {
    _ = windows
    return TestWindow(size: CGSize(width: 300, height: 300))
}
#endif
