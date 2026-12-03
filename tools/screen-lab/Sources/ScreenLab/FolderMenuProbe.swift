import AppKit
import TGUIKit
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI
import ChatListUI

enum FolderMenuProbe {
    static let titles = ["Personal", "Work", "Friends and family", "Travel", "Projects", "Reading list", "Design", "Music", "Family", "Games", "Sport", "News", "Markets", "Study", "Bots", "Channels", "Groups", "Later"]

    static func menuWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("LoomMenuWindow") }
    }

    static func menuView(_ window: NSWindow) -> LoomView? {
        func find(_ view: NSView) -> LoomView? {
            if let loom = view as? LoomView { return loom }
            for subview in view.subviews { if let found = find(subview) { return found } }
            return nil
        }
        return window.contentView.flatMap(find)
    }

    static func makeMenu(native: Bool) -> ContextMenu {
        let menu = ContextMenu(maxHeight: 288)
        for (i, title) in titles.enumerated() {
            menu.addItem(ChatListFolderMenuBench.item(title, checked: i % 4 == 1, enabled: i != 7, nativeCaption: native, context: LabAccount.context!))
        }
        return menu
    }

    static func run(_ args: [String]) -> Bool {
        let caption = args.first ?? "custom"
        let native = caption == "custom"
        let out = option("--out")
        let opens = Int(option("--opens") ?? "3") ?? 3
        Bootstrap.install()
        _ = LabLoom.environment
        LabAccount.open()
        LoomAppMenuHooks.context = { LabLoom.context($0) }
        let size = NSMakeSize(420, 640)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let window = Window(contentRect: NSRect(x: screen.minX + 40, y: screen.minY + 40, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = theme.colors.background
        window.contentView = View(frame: NSRect(origin: .zero, size: size))
        window.orderFrontRegardless()
        Measure.pump(0.5)
        let anchor = window.contentView!
        var openSamples: [Double] = []
        var scrollMeans: [Double] = []
        var scrollP99: [Double] = []
        var openKB: [Double] = []
        var closedKB: [Double] = []
        let base = Measure.footprintKB()
        var failed = false
        for n in 0 ..< opens {
            var appMenu: LoomAppMenu?
            let event = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 30, y: size.height - 30), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            let (open, ok) = Sample.take {
                autoreleasepool {
                    let menu = LoomAppMenu(menu: makeMenu(native: native))
                    appMenu = menu
                    menu.show(event: event, view: anchor)
                    return Measure.spin(until: { !menuWindows().isEmpty })
                }
            }
            if !ok { failed = true; print("foldermenu: no menu window"); break }
            openSamples.append(open.instructions)
            Measure.pump(0.8)
            openKB.append(Measure.footprintKB() - base)
            guard let menuWindow = menuWindows().first, let content = menuView(menuWindow), let scroll = content.firstScroll() else { failed = true; print("foldermenu: no scroll"); break }
            if n == 0, let out {
                try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
                if let image = Shot.captureOnScreen(menuWindow) { Shot.write(image, out + "/\(caption)-top.png") }
            }
            var frames: [Double] = []
            for step in 0 ..< 30 {
                let (frame, _) = Sample.take {
                    content.scroll(scroll, by: step < 15 ? 9 : -9)
                    menuWindow.displayIfNeeded()
                    return true
                }
                frames.append(frame.instructions)
                if n == 0, step == 14, let out {
                    Measure.pump(0.3)
                    if let image = Shot.captureOnScreen(menuWindow) { Shot.write(image, out + "/\(caption)-scrolled.png") }
                }
            }
            let sorted = frames.sorted()
            scrollMeans.append(frames.reduce(0, +) / Double(frames.count))
            scrollP99.append(sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))])
            LoomMenuPresenter.closeAll()
            appMenu = nil
            Measure.pump(0.8)
            closedKB.append(Measure.footprintKB() - base)
            _ = appMenu
        }
        window.orderOut(nil)
        func list(_ values: [Double]) -> String { values.map { String(format: "%.3f", $0) }.joined(separator: ",") }
        print("foldermenu \(caption) open=\(list(openSamples)) scrollMean=\(list(scrollMeans)) scrollP99=\(list(scrollP99)) openKB=\(list(openKB)) closedKB=\(list(closedKB)) scale=\(window.backingScaleFactor) failed=\(failed ? 1 : 0)")
        return !failed
    }
}
