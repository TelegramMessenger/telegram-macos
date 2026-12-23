import AppKit
import Foundation
import PlatformServices

public final class MacLoomAppHostSurface: NSObject, NSApplicationDelegate, NSWindowDelegate {
    public var onFinishLaunching: (() -> Void)?
    public var shouldTerminateAfterLastWindowClosed: (() -> Bool)?
    public var onWillTerminate: (() -> Void)?
    public var onWindowWillClose: (() -> Void)?

    public private(set) var window: NSWindow?

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        onFinishLaunching?()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        shouldTerminateAfterLastWindowClosed?() ?? true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }

    public func windowWillClose(_ notification: Notification) {
        onWindowWillClose?()
    }

    public var contentBoundsSize: CGSize? {
        window?.contentView?.bounds.size
    }

    public func openWindow(title: String, size: CGSize, minSize: CGSize, dark: Bool) {
        Platform.current.application.nativeMainMenu = makeMenu(title: title)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: minSize.width, height: minSize.height)
        window.appearance = Self.appearance(dark)
        window.delegate = self
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        Platform.current.application.activate(ignoringOtherApps: true)
    }

    public func setApplicationIcon(_ data: Data, expectedWidth: Int, expectedHeight: Int) {
        guard let image = NSImage(data: data),
              let representation = image.representations.first,
              representation.pixelsWide == expectedWidth,
              representation.pixelsHigh == expectedHeight else { return }
        image.size = NSSize(width: 512, height: 512)
        Platform.current.application.icon = image
    }

    public func applyAppearance(dark: Bool) {
        window?.appearance = Self.appearance(dark)
    }

    public func makeMenu(title: String) -> NSMenu {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Hide \(title)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")) //TODOLANG
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit \(title)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")) //TODOLANG
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit") //TODOLANG
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")) //TODOLANG
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")) //TODOLANG
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")) //TODOLANG
        editItem.submenu = editMenu
        menu.addItem(editItem)
        return menu
    }

    static func appearance(_ dark: Bool) -> NSAppearance? {
        if #available(macOS 10.14, *) {
            return NSAppearance(named: dark ? .darkAqua : .aqua)
        }
        return NSAppearance(named: .aqua)
    }
}
