import AppKit
import LoomCore
import LoomPlugins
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
    @_spi(StudioLab) public private(set) var dark = false
    private var pluginGeneration = 0

    private static let immediatePoints: Set<LoomPluginPoint> = [
        .floatingPanel, .sidePanel, .settings, .tab, .widget, .chatInputAccessory, .page, .modal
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

    public var opensImmediately: Bool { entry.map { Self.immediatePoints.contains($0.point) } ?? false }

    public var badges: [String: String] {
        var out: [String: String] = [:]
        for chat in StudioFixtureBackend.chats {
            if let peer = LoomPluginPeer(chat.peer), let title = sandbox.runtime.badgeTitle(for: peer) { out[chat.peer] = title }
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
        chrome.runtime.set("chats", .list(StudioFixtureBackend.chats.map { .record(["id": .string($0.peer), "title": .string($0.title), "text": .string($0.stageText), "badge": .string(badges[$0.peer] ?? "")]) }))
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

    @_spi(StudioLab) public var contentSize: CGSize {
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
