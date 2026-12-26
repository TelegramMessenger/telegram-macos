import Colors
import Foundation
import FoundationUtils
import LoomUI
@testable import InstantPageUI
import UITestSupport
#if os(macOS)
import Cocoa

typealias ReaderTestWindow = NSWindow
#else
import LoomSignalBridge

typealias ReaderTestWindow = PortableWindow
#endif

#if !canImport(ObjectiveC)
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif

func makeReaderWindow(_ size: CGSize) -> ReaderTestWindow {
    #if os(macOS)
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    return window
    #else
    return PortableWindow(size: size)
    #endif
}

func installReaderTheme() {
    #if os(macOS)
    _ = NSApplication.shared
    #endif
    TestTheme.install()
}
