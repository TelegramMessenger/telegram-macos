import ColorPalette
import Colors
import Foundation
import FoundationUtils
import LoomUI
import TelegramTheme
@testable import InstantPageUI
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
    TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: CGSize(width: 16, height: 16)) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
    telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false), animated: false)
}
