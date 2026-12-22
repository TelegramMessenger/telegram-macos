import PlatformMac
import PlatformServices
import AppKit
import Darwin
import LoomAppsCore
import LoomCore
@_spi(LoomTools) import LoomUI

public final class LoomAppHost: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let channel: LoomAppChannel
    private let headless: Bool
    private let bridge: LoomAppHostBridge
    private var appID = ""
    private var title = ""
    private var size = CGSize(width: LoomAppManifest.defaultWidth, height: LoomAppManifest.defaultHeight)
    private var grants: Set<String> = []
    private var dark = false
    private var greeted = false
    private var window: NSWindow?
    private var view: LoomView?
    private var libraries: LoomLibraries?
    private var notice: NSTextField?
    private var documents = 0
    private var inheritedFiles = 0

    init(channel: LoomAppChannel, headless: Bool) {
        self.channel = channel
        self.headless = headless
        self.bridge = LoomAppHostBridge(channel: channel)
        super.init()
    }

    public static func main(arguments: [String] = CommandLine.arguments) {
        signal(SIGPIPE, SIG_IGN)
        let output = dup(STDOUT_FILENO)
        if let null = FileHandle(forWritingAtPath: "/dev/null") {
            dup2(null.fileDescriptor, STDOUT_FILENO)
        }
        let headless = arguments.contains("--headless")
        let inherited = LoomAppHost.closeInheritedFiles(keeping: output)
        guard output >= 0, let channel = LoomAppChannel(duplicatingRead: STDIN_FILENO, write: output, label: "loomapps.host") else { exit(70) }
        close(output)
        let host = LoomAppHost(channel: channel, headless: headless)
        host.inheritedFiles = inherited
        MacPlatform.install()
        let application = Platform.current.application
        application.setActivationPolicy(headless ? .prohibited : .regular)
        application.delegate = host
        withExtendedLifetime(host) {
            application.run()
        }
    }

    static func closeInheritedFiles(keeping kept: Int32) -> Int {
        var closed = 0
        for descriptor in Int32(3)..<Int32(1024) where descriptor != kept {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { continue }
            let type = info.st_mode & S_IFMT
            if type == S_IFREG || type == S_IFDIR {
                close(descriptor)
                closed += 1
            }
        }
        return closed
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        channel.onFrame = { [weak self] frame in self?.handle(frame) }
        channel.onEnd = { _ in Platform.current.application.terminate() }
        channel.start()
        channel.send(LoomAppFrame(.ready, ["pid": .int(Int(getpid()))]))
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !headless
    }

    public func applicationWillTerminate(_ notification: Notification) {
        view?.runtime.stopSources()
        channel.close()
    }

    private func handle(_ frame: LoomAppFrame) {
        switch frame.message {
        case .hello:
            hello(frame)
        case .document:
            load(frame.blob)
        case .diagnostic:
            show(frame.string("message") ?? "")
        case .emit, .complete, .reply:
            bridge.handle(frame)
        case .theme:
            if let dark = frame.bool("dark") { applyTheme(dark) }
        case .probe:
            probe(frame)
        case .tap:
            tap(frame.string("id") ?? "")
        case .quit:
            Platform.current.application.terminate()
        case .ready, .subscribe, .unsubscribe, .call, .cancel, .probeResult, .log:
            break
        }
    }

    private func hello(_ frame: LoomAppFrame) {
        guard !greeted, LoomPlatform.supportsUntrustedContent, let id = frame.string("app"), LoomAppManifest.validID(id),
              let title = frame.string("title"), LoomAppManifest.validTitle(title),
              let width = frame.int("width"), LoomAppManifest.widths.contains(width),
              let height = frame.int("height"), LoomAppManifest.heights.contains(height) else {
            Platform.current.application.terminate()
            return
        }
        greeted = true
        appID = id
        self.title = title
        size = CGSize(width: width, height: height)
        grants = Set((frame.list("grants") ?? []).compactMap(\.asString)).intersection(LoomAppManifest.allowedPermissions)
        dark = frame.bool("dark") ?? false
        libraries = bridge.libraries(appID: id, title: title, grants: grants)
        setIcon(frame.blob)
        guard !headless else { return }
        Platform.current.application.nativeMainMenu = makeMenu()
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: LoomAppManifest.widths.lowerBound, height: LoomAppManifest.heights.lowerBound)
        window.appearance = LoomAppHost.appearance(dark)
        window.delegate = self
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        Platform.current.application.activate(ignoringOtherApps: true)
    }

    private func setIcon(_ data: Data) {
        guard let pixels = LoomAppManifest.iconSize(data), let image = NSImage(data: data),
              let representation = image.representations.first,
              representation.pixelsWide == pixels.width, representation.pixelsHigh == pixels.height else { return }
        image.size = NSSize(width: 512, height: 512)
        Platform.current.application.icon = image
    }

    private func load(_ bytes: Data) {
        guard greeted, let libraries else { return }
        let document: Document
        do {
            document = try Document(data: bytes, limits: DecodeLimits())
        } catch {
            return show("The app could not be loaded.")
        }
        if let violation = libraries.violation(document, trust: .user) {
            return show(violation)
        }
        var context = LoomUIContext(theme: dark ? .dark : .light, localize: { $0 })
        context.libraries = libraries
        documents += 1
        #if DEBUG
        if let view {
            view.reload(context: context, document: document)
            hideNotice()
            return
        }
        #endif
        let view = LoomView(document: document, context: context, frame: NSRect(origin: .zero, size: window?.contentView?.bounds.size ?? size), trust: .user)
        view.autoresizingMask = [.width, .height]
        self.view = view
        window?.contentView = view
        hideNotice()
    }

    static func appearance(_ dark: Bool) -> NSAppearance? {
        if #available(macOS 10.14, *) {
            return NSAppearance(named: dark ? .darkAqua : .aqua)
        }
        return NSAppearance(named: .aqua)
    }

    private func applyTheme(_ dark: Bool) {
        guard dark != self.dark else { return }
        self.dark = dark
        window?.appearance = LoomAppHost.appearance(dark)
        view?.replaceTheme(dark ? .dark : .light)
    }

    private func show(_ message: String) {
        let text = String(message.prefix(512))
        if let notice {
            notice.stringValue = text
            return
        }
        let field = NSTextField(wrappingLabelWithString: text)
        field.textColor = .systemRed
        field.font = .systemFont(ofSize: 12)
        field.frame = NSRect(x: 12, y: 12, width: size.width - 24, height: 64)
        field.autoresizingMask = [.width]
        notice = field
        if let content = window?.contentView {
            content.addSubview(field)
        }
    }

    private func hideNotice() {
        notice?.removeFromSuperview()
        notice = nil
    }

    private func settle() {
        guard let view else { return }
        for _ in 0..<3 {
            _ = view.runtime.flush()
            view.updateNow()
        }
    }

    private func probe(_ request: LoomAppFrame) {
        settle()
        let rows = view?.agentProbe(element: request.string("element"), question: request.string("question"), tokens: request.int("tokens") ?? 8000) ?? []
        channel.send(LoomAppFrame(.probeResult, [
            "elements": .list(rows),
            "documents": .int(documents),
            "notice": .string(notice?.stringValue ?? ""),
            "subscriptions": .int(bridge.activeSubscriptions),
            "icon": .bool(Platform.current.application.icon?.size.width == 512),
            "inheritedFiles": .int(inheritedFiles),
            "sandboxed": .bool(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil),
        ]))
    }

    private func tap(_ id: String) {
        settle()
        guard !id.isEmpty, let view, let element = view.elements(where: { $0.style.id == id }, limit: 1).first else { return }
        _ = view.automationTap(element)
    }

    func makeMenu() -> NSMenu {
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

    public func windowWillClose(_ notification: Notification) {
        view?.runtime.stopSources()
    }
}
