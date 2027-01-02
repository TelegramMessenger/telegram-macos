import Foundation
import LoomAppsCore
import LoomCore
@_spi(LoomTools) import LoomUI
import PlatformServices

public final class LoomAppHost {
    private let channel: LoomAppChannel
    let headless: Bool
    private let bridge: LoomAppHostBridge
    let surface: LoomAppHostSurface
    private(set) var title = ""
    private var size = CGSize(width: LoomAppManifest.defaultWidth, height: LoomAppManifest.defaultHeight)
    private var grants: Set<String> = []
    private var dark = false
    private var greeted = false
    private var page: LoomApplicationPage?
    private var view: (any LoomPageView)? { page?.platformView }
    private var notice: LoomApplicationPage?
    private var noticeText = ""
    private var libraries: LoomLibraries?
    private var documents = 0
    private let inheritedFiles: Int

    init(channel: LoomAppChannel, headless: Bool, surface: LoomAppHostSurface, inheritedFiles: Int = 0) {
        self.surface = surface
        self.inheritedFiles = inheritedFiles
        self.channel = channel
        self.headless = headless
        self.bridge = LoomAppHostBridge(channel: channel)
        surface.attach(self)
    }

    func didFinishLaunching() {
        channel.onFrame = { [weak self] frame in self?.handle(frame) }
        channel.onEnd = { [weak self] _ in self?.surface.terminate() }
        channel.start()
        channel.send(LoomAppFrame(.ready, ["pid": .int(Int(ProcessInfo.processInfo.processIdentifier))]))
    }

    func willTerminate() {
        view?.stopSources()
        channel.close()
    }

    func windowWillClose() {
        view?.stopSources()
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
            surface.terminate()
        case .ready, .subscribe, .unsubscribe, .call, .cancel, .probeResult, .log:
            break
        }
    }

    private func hello(_ frame: LoomAppFrame) {
        guard !greeted, LoomPlatform.supportsUntrustedContent, let id = frame.string("app"), LoomAppManifest.validID(id),
              let title = frame.string("title"), LoomAppManifest.validTitle(title),
              let width = frame.int("width"), LoomAppManifest.widths.contains(width),
              let height = frame.int("height"), LoomAppManifest.heights.contains(height) else {
            surface.terminate()
            return
        }
        greeted = true
        self.title = title
        size = CGSize(width: width, height: height)
        grants = Set((frame.list("grants") ?? []).compactMap(\.asString)).intersection(LoomAppManifest.allowedPermissions)
        dark = frame.bool("dark") ?? false
        libraries = bridge.libraries(appID: id, title: title, grants: grants)
        setIcon(frame.blob)
        guard !headless else { return }
        surface.openWindow(
            title: title,
            size: size,
            minSize: CGSize(width: LoomAppManifest.widths.lowerBound, height: LoomAppManifest.heights.lowerBound),
            dark: dark
        )
    }

    private func setIcon(_ data: Data) {
        guard let pixels = LoomAppManifest.iconSize(data) else { return }
        surface.setApplicationIcon(data, expectedWidth: pixels.width, expectedHeight: pixels.height)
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
        context.sandboxHost = .miniApp
        documents += 1
        #if DEBUG
        if let page {
            page.reload(context: context, document: document)
            hideNotice()
            return
        }
        #endif
        let page = LoomApplicationPage(id: "miniapp", document: document, context: context, initialState: [:],
                                       frame: CGRect(origin: .zero, size: surface.contentBoundsSize ?? size), trust: .user)
        guard let view = page.platformView, view.limitExceeded == nil else { return show("The app could not be loaded.") }
        self.page = page
        page.startSources()
        view.autoresizingMask = [.width, .height]
        surface.show(view)
        hideNotice()
    }

    private func applyTheme(_ dark: Bool) {
        guard dark != self.dark else { return }
        self.dark = dark
        surface.applyAppearance(dark: dark)
        view?.replaceTheme(dark ? .dark : .light)
    }

    private func show(_ message: String) {
        let text = String(message.prefix(512))
        noticeText = text
        notice?.platformView.removeFromSuperview()
        let document = Document(
            nodes: [
                Node(kind: .text, props: [
                    Prop(.text, .constant(.string(text))),
                    Prop(.fontSize, .constant(.double(12))),
                    Prop(.foreground, .constant(.string("#ff3b30"))),
                ])
            ],
            root: 0
        )
        let context = LoomUIContext(theme: dark ? .dark : .light, localize: { $0 })
        let notice = LoomApplicationPage(id: "app.notice", document: document, context: context, initialState: [:],
                                         frame: CGRect(x: 12, y: 12, width: size.width - 24, height: 64), trust: .app)
        notice.startSources()
        notice.platformView.autoresizingMask = [.width]
        self.notice = notice
        surface.showNotice(notice.platformView)
    }

    private func hideNotice() {
        notice?.platformView.removeFromSuperview()
        notice = nil
        noticeText = ""
    }

    private func settle() {
        guard let view else { return }
        for _ in 0..<3 {
            view.flushState()
            view.updateNow()
        }
    }

    private func probe(_ request: LoomAppFrame) {
        settle()
        let rows = view.map { inspectionValues($0.agentTree(limit: 400, details: true, element: request.string("element"), question: request.string("question"), tokens: request.int("tokens") ?? 8000)) } ?? []
        channel.send(LoomAppFrame(.probeResult, [
            "elements": .list(rows),
            "documents": .int(documents),
            "notice": .string(noticeText),
            "subscriptions": .int(bridge.activeSubscriptions),
            "icon": .bool(Platform.current.application.icon?.size.width == 512),
            "inheritedFiles": .int(inheritedFiles),
            "sandboxed": .bool(surface.isContained),
        ]))
    }

    private func tap(_ id: String) {
        settle()
        guard !id.isEmpty, let view, let element = view.element(withId: id) else { return }
        _ = view.automationTap(element)
    }
}
