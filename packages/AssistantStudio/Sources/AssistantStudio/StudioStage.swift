import AppKit
import Foundation
import LoomCore
import LoomPlugins
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI

private final class StudioStagePluginSlot: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

public final class StudioStage {
    public let package: LoomPluginPackage
    public let chrome: LoomView
    public private(set) var entry: LoomPluginManifest.Entry?
    public private(set) var log: [String] = []
    public private(set) var pluginView: LoomView?
    public private(set) var lastRun: [String: Any] = [:]
    public var onChange: (() -> Void)?
    public var onClose: (() -> Void)?
    let sandbox: StudioSandbox
    private var session: LoomPluginSession?
    private var dark = false
    private var pluginGeneration = 0

    static let chats: [(String, String, String)] = [
        (StudioFixtureBackend.workChat, "Design Team", "Lena: the new mockups are in"),
        (StudioFixtureBackend.backendChat, "Backend", "Deploy finished"),
        (StudioFixtureBackend.friendChat, "Anna", "See you at 7?"),
        (StudioFixtureBackend.familyChat, "Mom", "Call me when you can"),
        (StudioFixtureBackend.newsChannel, "Rust News", "Rust 2.0 is out")
    ]

    public init(package: LoomPluginPackage) throws {
        self.package = package
        sandbox = try StudioSandbox(package: package)
        let document = try StudioPanelDocuments.document(StudioPanelDocuments.stage)
        chrome = LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:],
                          frame: CGRect(x: 0, y: 0, width: 420, height: 120), trust: .app)
        chrome.onEmit = { [weak self] name, _ in self?.handle(name) }
        chrome.media = { [weak self] element, _ in
            guard let self, let view = self.pluginView, element.style.image == self.pluginSource else { return nil }
            return StudioStagePluginSlot(view: view)
        }
        let runtime = sandbox.runtime
        runtime.showNotification = { [weak self] title, body in self?.append("notification: \(title) — \(body)") }
        runtime.showPanel = { [weak self] contribution, _ in self?.append("opens the panel \(contribution.entryID)") }
        runtime.confirmWrite = { [weak self] _, _, completion in
            self?.append("proposed a Telegram write; the sandbox never writes (the app asks the user to confirm each one)")
            completion(nil)
        }
        runtime.confirmLocalWrite = { [weak self] _, _, completion in
            self?.append("proposed a write; declined in the sandbox")
            completion(false)
        }
        runtime.confirmAction = { [weak self] _, heading, _, _, _, completion in
            self?.append("asked to confirm: \(heading) (declined in the sandbox)")
            completion(false)
        }
        runtime.openURLAction = { [weak self] _, url, completion in
            self?.append("open \(url.absoluteString): blocked in the sandbox")
            completion(false)
        }
        runtime.copyTextAction = { [weak self] text in
            self?.append("copied \(text.prefix(60))")
            return true
        }
        runtime.openChatAction = { [weak self] peer, _ in
            self?.append("open chat \(peer.id)")
            return true
        }
    }

    deinit {
        session?.cancel()
    }

    public var size: CGSize {
        guard let entry else { return CGSize(width: 360, height: 480) }
        switch entry.point {
        case .sidePanel: return CGSize(width: 320, height: 560)
        case .settings: return CGSize(width: 420, height: 480)
        case .tab: return CGSize(width: 380, height: 620)
        case .widget: return entry.size == .compact ? CGSize(width: 290, height: 156) : CGSize(width: 290, height: 320)
        case .chatInputAccessory: return CGSize(width: 420, height: 44)
        case .page, .chatListMenu, .emptyChat: return CGSize(width: 640, height: 560)
        case .modal: return CGSize(width: 440, height: 520)
        default: return CGSize(width: 360, height: 480)
        }
    }

    public var opensImmediately: Bool {
        guard let entry else { return false }
        switch entry.point {
        case .floatingPanel, .sidePanel, .settings, .tab, .widget, .chatInputAccessory, .page, .modal: return true
        default: return false
        }
    }

    public var badges: [String: String] {
        var out: [String: String] = [:]
        for chat in Self.chats {
            if let peer = LoomPluginPeer(chat.0), let title = sandbox.runtime.badgeTitle(for: peer) { out[chat.0] = title }
        }
        return out
    }

    public func open(entry id: String?, dark: Bool) throws {
        let entry = try sandbox.entry(id)
        self.entry = entry
        self.dark = dark
        session?.cancel()
        session = nil
        pluginView = nil
        log = []
        let point = entry.point.background ? "background" : entry.point.rawValue
        let payload: String
        switch entry.point {
        case .command: payload = "/\(entry.trigger ?? "") status"
        case .link: payload = "tg://plugin?id=\(package.manifest.id)&route=\(entry.trigger ?? "")&payload=demo"
        default: payload = ""
        }
        let badges = self.badges
        chrome.runtime.set("point", .string(point))
        chrome.runtime.set("title", .string(entry.title))
        chrome.runtime.set("plugin", .string(package.manifest.name))
        chrome.runtime.set("payload", .string(payload))
        chrome.runtime.set("chats", .list(Self.chats.map { .record(["id": .string($0.0), "title": .string($0.1), "text": .string($0.2), "badge": .string(badges[$0.0] ?? "")]) }))
        chrome.update(context: LoomUIContext(theme: dark ? .dark : .light, localize: { $0 }))
        syncPlugin()
        syncLog()
        if opensImmediately { try activate() }
        onChange?()
    }

    @discardableResult
    public func activate() throws -> LoomView {
        guard let entry else { throw StudioError("open an entry first") }
        guard !entry.point.background else { throw StudioError("\(entry.id) runs in the background; use Run once") }
        session?.cancel()
        let payload = entry.point == .command ? "status" : (entry.point == .link ? "demo" : "")
        let context = StudioSandbox.context(for: entry, payload: payload)
        guard let item = sandbox.runtime.contributions(context).first(where: { $0.entryID == entry.id }) else {
            throw StudioError(sandbox.notice() ?? "the extension is disabled")
        }
        let session = try sandbox.runtime.open(item, context: context, gesture: sandbox.runtime.userGesture(plugin: item.pluginID))
        guard let view = session.makeView(theme: dark ? .dark : .light, frame: CGRect(origin: .zero, size: size)) else {
            throw StudioError.budget(sandbox.notice() ?? "the extension stopped while opening")
        }
        view.updateNow()
        self.session = session
        pluginView = view
        pluginGeneration += 1
        syncPlugin()
        append("opened \(entry.point.rawValue) “\(entry.title)” with the sample account")
        onChange?()
        return view
    }

    @discardableResult
    public func runBackground() -> [String: Any] {
        guard let entry, entry.point.background else { return [:] }
        lastRun = sandbox.runBackground(entryID: entry.id)
        let reads = (lastRun["reads"] as? [String]) ?? []
        append((lastRun["ok"] as? Bool == true ? "ran in \(lastRun["ms"] ?? 0) ms" : "failed: \(lastRun["error"] ?? "")") + (reads.isEmpty ? "" : " · read " + reads.joined(separator: ", ")))
        for line in (lastRun["journal"] as? [String]) ?? [] { append("journal: " + line) }
        onChange?()
        return lastRun
    }

    public func close() {
        session?.cancel()
        session = nil
        pluginView = nil
        syncPlugin()
        let callback = onClose
        onClose = nil
        callback?()
    }

    public func snapshotPNG() -> Data? {
        let size = contentSize
        let scale: CGFloat = 2
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor((dark ? LoomTheme.dark : LoomTheme.light).color(nil, default: "background"))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let chromeFrame = chrome.frame
        defer { chrome.frame = chromeFrame }
        chrome.frame = CGRect(origin: .zero, size: size)
        var layers: [(view: LoomView, frame: CGRect)] = [(chrome, chrome.frame)]
        if let pluginView {
            layers.append((pluginView, CGRect(x: (size.width - self.size.width) / 2, y: 0, width: self.size.width, height: self.size.height)))
        }
        for layer in layers {
            let saved = layer.view.frame
            defer { layer.view.frame = saved }
            layer.view.frame = layer.frame
            layer.view.updateNow()
            guard let png = LoomView.withSoftwareSnapshot({ layer.view.snapshotPNG(scale: scale) }),
                  let image = NSBitmapImageRep(data: png)?.cgImage else { return nil }
            context.draw(image, in: CGRect(x: layer.frame.minX * scale, y: layer.frame.minY * scale,
                                           width: layer.frame.width * scale, height: layer.frame.height * scale))
        }
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    var contentSize: CGSize {
        let width = max(420, size.width + 28)
        return CGSize(width: width, height: chromeHeight(width: width) + (pluginView == nil ? 0 : size.height + 14))
    }

    private func handle(_ name: String) {
        switch name {
        case "open": do { try activate() } catch { append("\(StudioDeveloperSession.describe(error))") }
        case "runBackground": runBackground()
        case "close": close()
        default: break
        }
    }

    private func append(_ line: String) {
        log.append(line)
        if log.count > 40 { log.removeFirst(log.count - 40) }
        syncLog()
        onChange?()
    }

    private var pluginSource: String {
        "stage:plugin:\(pluginGeneration)"
    }

    private func syncPlugin() {
        chrome.runtime.set("pluginSource", .string(pluginView == nil ? "" : pluginSource))
        chrome.runtime.set("pluginWidth", .double(Double(size.width)))
        chrome.runtime.set("pluginHeight", .double(Double(size.height)))
    }

    private func syncLog() {
        let shown = log.suffix(8)
        let first = log.count - shown.count
        chrome.runtime.set("log", .list(shown.enumerated().map { .record(["key": .string("\(first + $0.offset)"), "text": .string($0.element)]) }))
        chrome.updateNow()
    }

    func chromeHeight(width: CGFloat) -> CGFloat {
        let saved = chrome.frame
        if abs(saved.width - width) > 0.5 {
            chrome.frame = CGRect(x: saved.minX, y: saved.minY, width: width, height: saved.height)
        }
        defer { if chrome.frame != saved { chrome.frame = saved } }
        chrome.updateNow()
        guard let stack = chrome.element(id: "stage.chrome") else { return 0 }
        return ceil(stack.frame.height)
    }
}

public final class StudioStageWindow: NSObject, NSWindowDelegate {
    private static var open: [StudioStageWindow] = []
    public let stage: StudioStage
    public let window: NSWindow

    init(stage: StudioStage) {
        self.stage = stage
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 640), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Sandbox · \(stage.package.manifest.name)"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = stage.chrome
        stage.onChange = { [weak self] in self?.fit() }
        stage.onClose = { [weak self] in self?.window.close() }
        fit()
    }

    @discardableResult
    public static func present(_ stage: StudioStage) -> StudioStageWindow {
        let host = StudioStageWindow(stage: stage)
        open.append(host)
        host.window.center()
        host.window.makeKeyAndOrderFront(nil)
        return host
    }

    public func close() {
        window.close()
    }

    func fit() {
        window.setContentSize(stage.contentSize)
    }

    public func windowWillClose(_ notification: Notification) {
        stage.close()
        Self.open.removeAll { $0 === self }
    }
}
