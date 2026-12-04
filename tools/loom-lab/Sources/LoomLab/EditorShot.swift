import AppKit
import LoomCompiler
import LoomCore
import LoomPlugins
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import LoomTools
import LoomGalleryDemos
import LoomTelegramLab

enum EditorShot {
    static func capture(demo: String, out: String, actions: [String]) -> Bool {
        let size = actions.first { $0.hasPrefix("size:") }.flatMap { a -> CGSize? in
            let v = a.dropFirst(5).split(separator: "x").compactMap { Double($0) }
            return v.count == 2 ? CGSize(width: v[0], height: v[1]) : nil
        } ?? CGSize(width: 1240, height: 780)
        let isolatedDefaults = UserDefaults(suiteName: "LoomLab.EditorShot.\(UUID().uuidString)") ?? .standard
        let layoutStore = LoomEditorLayoutStore(defaults: isolatedDefaults, prefix: "shot.")
        let browser: LoomEditorBrowserView?
        if demo.hasPrefix("browser:"), let index = LoomGallery.pages.firstIndex(where: { $0.id == String(demo.dropFirst(8)) }) {
            browser = LoomEditorBrowserView(items: GalleryHost.items(), selected: index, frame: NSRect(origin: .zero, size: size), layoutStore: layoutStore)
        } else {
            browser = nil
        }
        var config: LoomEditorConfiguration?
        if browser != nil {
            config = nil
        } else if demo.hasPrefix("gallery:"), let page = LoomGallery.page(String(demo.dropFirst(8))) {
            config = GalleryHost.configuration(page)
        } else if demo.hasPrefix("telegram:"), let page = TelegramReadLibrary.galleryPage(String(demo.dropFirst(9))) {
            config = GalleryHost.telegramConfiguration(page)
        } else if demo.hasPrefix("plugin:"), let page = LoomPluginGallery.page(String(demo.dropFirst(7))) {
            config = GalleryHost.pluginConfiguration(page)
        } else if demo.hasPrefix("galleryfile:"), let source = try? String(contentsOfFile: String(demo.dropFirst(12)), encoding: .utf8) {
            config = GalleryHost.configuration(LoomGalleryPage(id: "file", title: "file", summary: "", source: source))
        } else {
            config = labEditorConfiguration(demoURL(demo))
        }
        config?.layoutStore = layoutStore

        LoomView.framesIgnoreOcclusion = true
        let origin = actions.contains("onscreen") ? CGPoint(x: 60, y: 60) : CGPoint(x: -14000, y: 40)
        let window = UnfocusedWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.isReleasedWhenClosed = false
        window.title = "Loom · \(demo)"
        window.appearance = NSAppearance(named: actions.contains("dark") ? .darkAqua : .aqua)
        let standalone = config.map { LoomEditorView($0, frame: NSRect(origin: .zero, size: size)) }
        window.contentView = browser.map { $0 as NSView } ?? standalone
        window.setContentSize(size)
        window.contentView?.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        defer { window.close() }
        let deadline = CACurrentMediaTime() + 5
        while let browser, browser.editor?.preview == nil, browser.editor?.errorText == nil, CACurrentMediaTime() < deadline { pump(0.005) }
        guard let editor = browser?.editor ?? standalone else { return false }
        if browser != nil && editor.preview == nil && editor.errorText == nil { return false }
        pump(0.3)
        for action in actions {
            let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
            let arg = parts.count > 1 ? parts[1] : ""
            switch parts[0] {
            case "caret":
                editor.select(NSRange(location: Int(arg) ?? 0, length: 0))
            case "find":
                let r = (editor.source as NSString).range(of: arg)
                if r.location != NSNotFound { editor.select(NSRange(location: NSMaxRange(r), length: 0)) }
            case "type":
                editor.type(arg.replacingOccurrences(of: "\\n", with: "\n"))
            case "accept":
                editor.acceptCompletion()
            case "complete":
                editor.triggerCompletion()
            case "movedown":
                editor.moveCompletion(Int(arg) ?? 1)
            case "moveup":
                editor.moveCompletion(-(Int(arg) ?? 1))
            case "hovercode":
                _ = editor.hoverCode(symbol: arg)
            case "sighelp":
                editor.showSignatureHelp()
            case "library":
                if arg.isEmpty {
                    editor.setLibraryBrowserVisible(true)
                } else {
                    editor.searchLibraryBrowser(arg)
                }
            case "libraryfilter":
                switch arg.lowercased() {
                case "libraries", "libs": editor.filterLibraryBrowser(.libraries)
                case "prelude": editor.filterLibraryBrowser(.prelude)
                case "stdlib": editor.filterLibraryBrowser(.stdlib)
                case "views": editor.filterLibraryBrowser(.views)
                case "modifiers", "mods": editor.filterLibraryBrowser(.modifiers)
                default: editor.filterLibraryBrowser(.all)
                }
            case "librarypick":
                _ = editor.selectLibraryBrowserItem(arg)
            case "libraryinsert":
                _ = editor.insertSelectedLibraryBrowserItem()
            case "inspect":
                editor.setInspecting(true)
            case "hover", "pick":
                let xy = arg.split(separator: ",").compactMap { Double($0) }
                if xy.count == 2 {
                    let p = CGPoint(x: xy[0], y: xy[1])
                    parts[0] == "hover" ? editor.hover(previewPoint: p) : editor.pick(previewPoint: p)
                }
            case "dark":
                editor.selectTheme(1)
            case "reveal":
                _ = editor.preview?.reveal(id: arg, animated: false, flash: false)
            case "tree":
                editor.showTree()
            case "scenario":
                editor.selectScenario(arg)
            case "profile":
                editor.showProfile()
            case "journal":
                editor.showJournal()
            case "treepick":
                if let e = editor.preview?.elements(where: { $0.style.id == arg }).first { editor.selectInTree(e) }
            case "tap":
                editor.tapDemoElement(arg)
            case "tool":
                if let tool = LoomDemoTool(rawValue: arg) { editor.showTool(tool) }
            case "toolprint":
                print(editor.demoToolText)
            case "bounds":
                editor.setDemoBoundsOverlay(true)
            case "perf":
                editor.setDemoPerformanceOverlay(true)
            case "keys":
                editor.setDemoLocalizationKeys(true)
            case "rtl":
                editor.toggleDemoDirection()
            case "locale":
                editor.setDemoLocale(Int(arg) ?? 0)
            case "golden":
                editor.captureDemoSnapshot()
                editor.setDemoGolden()
            case "compare":
                editor.captureDemoSnapshot()
                editor.compareDemoSnapshot()
            case "quickfix":
                editor.applyDemoQuickFix()
            case "record":
                editor.startDemoRecording()
            case "stop":
                editor.stopDemoRecording()
            case "replay":
                editor.playDemoRecording()
                print(editor.demoRecordedTest ?? "")
            case "agent":
                editor.runDemoAgent(arg, arguments: "{}")
            case "store":
                let fields = arg.split(separator: "=", maxSplits: 1).map(String.init)
                if fields.count == 2 { try? editor.writeDemoStore(fields[0], json: fields[1]) }
            case "key", "keydown", "keyup":
                if let preview = editor.preview {
                    if parts[0] != "keyup" { GalleryBench.send(preview, arg, down: true) }
                    if parts[0] == "key" { pump(0.05) }
                    if parts[0] != "keydown" { GalleryBench.send(preview, arg, down: false) }
                }
            case "click", "drag":
                let v = arg.split(separator: ",").compactMap { Double($0) }
                if let preview = editor.preview, v.count >= 2 {
                    func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
                        let p = preview.convert(NSPoint(x: x, y: y), to: nil)
                        guard let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                        switch type {
                        case .leftMouseDown: preview.mouseDown(with: e)
                        case .leftMouseDragged: preview.mouseDragged(with: e)
                        default: preview.mouseUp(with: e)
                        }
                    }
                    let end = v.count >= 4 ? (v[2], v[3]) : (v[0], v[1])
                    send(.leftMouseDown, v[0], v[1])
                    if parts[0] == "drag" {
                        for i in 1...12 {
                            let t = Double(i) / 12
                            send(.leftMouseDragged, v[0] + (end.0 - v[0]) * t, v[1] + (end.1 - v[1]) * t)
                            pump(0.016)
                        }
                    }
                    send(.leftMouseUp, end.0, end.1)
                }
            case "hold":
                let p = arg.split(separator: ":").map(String.init)
                if let preview = editor.preview, let name = p.first {
                    GalleryBench.send(preview, name, down: true)
                    pump(p.count > 1 ? Double(p[1]) ?? 0.5 : 0.5)
                    GalleryBench.send(preview, name, down: false)
                }
            case "wait":
                pump(Double(arg) ?? 0.5)
            case "width":
                editor.selectWidth(Int(arg) ?? 0)
            case "preset":
                if let preset = LoomPreviewDevicePreset(rawValue: arg) { editor.selectPreviewPreset(preset) }
            case "zoom":
                if let z = Double(arg) { editor.setPreviewZoom(CGFloat(z)) }
            case "minimap":
                editor.setMinimapVisible(arg != "off")
            case "focus":
                editor.setFocusMode(arg != "off")
            case "sidebar":
                browser?.setSidebarVisible(arg != "hide", animated: false)
            case "panel":
                editor.setBottomPanelVisible(arg != "hide", animated: false)
            case "tab":
                editor.selectBottomTab(arg)
            case "runtests":
                editor.runTests()
            case "quickopen":
                browser?.openQuickOpen()
                if !arg.isEmpty { browser?.filterQuickOpen(arg) }
            case "palette":
                editor.openCommandPalette()
                if !arg.isEmpty { editor.filterCommandPalette(arg) }
            default:
                break
            }
            pump(0.3)
        }
        pump(0.4)
        print("completions: \(editor.completionLabels.prefix(8).joined(separator: ", "))")
        if let doc = editor.completionSelectedDoc { print("completionDoc: \(doc.qualifiedName) [\(doc.kind.badgeText)]") }
        if let hovered = editor.hoveredDoc { print("hovered: \(hovered.qualifiedName) [\(hovered.kind.badgeText)]") }
        if let sig = editor.signatureHelp { print("sighelp: \(sig.signature) active=\(sig.activeParameter)") }
        if editor.isLibraryBrowserVisible { print("library: \(editor.libraryBrowserItems.count) items selected=\(editor.libraryBrowserSelectedDoc?.qualifiedName ?? "none")") }
        print("selected: \(editor.selectedCode.prefix(60))")
        print("outlined nodes: \(editor.outlinedNodes.count)")
        if let e = editor.errorText { print("error: \(e)") }
        if demo.hasPrefix("browser:") { print("pane: \(editor.demoToolText.prefix(1200))") }
        if actions.contains("tree") { print(editor.treeRows.prefix(40).joined(separator: "\n")) }
        return captureWindow(window, out: out)
    }

    static func captureWindow(_ window: NSWindow, out: String) -> Bool {
        let bytes = windowImage(window).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
            ?? softwareImage(window)
        guard let bytes else { return false }
        do {
            try bytes.write(to: URL(fileURLWithPath: out), options: .atomic)
            return true
        } catch {
            print(error)
            return false
        }
    }

    private static func windowImage(_ window: NSWindow) -> CGImage? {
        guard let screenHeight = NSScreen.screens.first?.frame.height, window.windowNumber > 0 else { return nil }
        var rect = window.frame
        var ids = [CGWindowID(window.windowNumber)]
        for child in window.childWindows ?? [] where child.isVisible {
            rect = rect.union(child.frame)
            ids.insert(CGWindowID(child.windowNumber), at: 0)
        }
        let cgRect = CGRect(x: rect.minX, y: screenHeight - rect.maxY, width: rect.width, height: rect.height)
        let pointers = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let array = pointers.withUnsafeBufferPointer({ CFArrayCreate(kCFAllocatorDefault, UnsafeMutablePointer(mutating: $0.baseAddress), ids.count, nil) }) else { return nil }
        return CGImage(windowListFromArrayScreenBounds: cgRect, windowArray: array, imageOption: [.bestResolution])
    }

    private static func softwareImage(_ window: NSWindow) -> Data? {
        guard let root = window.contentView, let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return nil }
        root.layoutSubtreeIfNeeded()
        func loomViews(in view: NSView) -> [LoomView] {
            guard !view.isHidden else { return [] }
            if let loom = view as? LoomView { return [loom] }
            return view.subviews.flatMap(loomViews)
        }
        func textFields(in view: NSView) -> [NSTextField] {
            guard !view.isHidden else { return [] }
            if let field = view as? NSTextField { return [field] }
            return view.subviews.flatMap(textFields)
        }
        root.cacheDisplay(in: root.bounds, to: bitmap)
        guard let composed = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: bitmap.pixelsWide, pixelsHigh: bitmap.pixelsHigh,
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                             bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: composed) else { return nil }
        composed.size = root.bounds.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let isDark = window.appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let background = isDark ? NSColor(srgbRed: 0.063, green: 0.094, blue: 0.125, alpha: 1)
            : NSColor(srgbRed: 0.957, green: 0.957, blue: 0.957, alpha: 1)
        background.setFill()
        root.bounds.fill()
        func draw(_ bitmap: NSBitmapImageRep, in frame: NSRect) {
            let image = NSImage(size: bitmap.size)
            image.addRepresentation(bitmap)
            image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
        }
        draw(bitmap, in: root.bounds)
        for loom in loomViews(in: root) {
            loom.updateNow()
            if let png = LoomView.withSoftwareSnapshot({ loom.snapshotPNG(scale: 2) }), let image = NSImage(data: png) {
                image.draw(in: loom.convert(loom.bounds, to: root))
                for field in textFields(in: loom) where !field.bounds.isEmpty {
                    if let overlay = field.bitmapImageRepForCachingDisplay(in: field.bounds) {
                        field.cacheDisplay(in: field.bounds, to: overlay)
                        draw(overlay, in: field.convert(field.bounds, to: root))
                    }
                }
                for case let label as NSTextField in loom.superview?.subviews ?? [] where !label.isHidden && label !== loom {
                    if let overlay = label.bitmapImageRepForCachingDisplay(in: label.bounds) {
                        label.cacheDisplay(in: label.bounds, to: overlay)
                        draw(overlay, in: label.convert(label.bounds, to: root))
                    }
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        print("capture: software (window server unavailable)")
        return composed.representation(using: .png, properties: [:])
    }
}

private final class UnfocusedWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        screen == nil ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}
