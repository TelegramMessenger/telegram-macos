#if DEBUG || LOOM_BENCH
import Cocoa
import TGUIKit
import LoomCore
import LoomUI
import LoomTelegram
import InputDataUI
import ChatHistoryModel
import TelegramContext
import TelegramTheme
import SwiftSignalKit

public final class ChatSavedRowsLoomBench {
    public let view: NSView
    public let loom: LoomView
    public let rows: LoomChatRows
    private let entries: [ChatHistoryEntry]
    private let presentation: TelegramPresentationTheme
    private var target: Target?

    private final class Target {
        weak var loom: LoomView?
        var published = 0
    }

    public init?(context: any AccountContextProtocol, environment: LoomUIEnvironment, source: ChatBubbleLoomBench, size: NSSize, compact: Bool, legacyDocument: URL? = nil) {
        let history = source.savedHistory()
        let presentation = ChatBubbleCorpus.chatTheme ?? theme
        let rows = LoomChatRows(interaction: history.interaction, drawn: legacyDocument == nil)
        self.rows = rows
        self.entries = history.entries
        self.presentation = presentation
        let loaded: Document?
        if let legacyDocument {
            loaded = (try? Data(contentsOf: legacyDocument)).flatMap { try? Document(data: $0) }
        } else {
            loaded = try? LoomScreenSource.bundled(id: "peermedia.savedmessages", bundle: .module).bundledDocument()
        }
        guard let document = loaded else { return nil }
        let target = Target()
        let entries = history.entries
        let saved = LoomLibraries([LoomTelegramLibraries.peerMediaSavedMessages])
        saved.implementSource("peerMediaSavedMessages.state") { [weak rows, weak target] _, _, update in
            guard let rows, let loom = target?.loom else { return {} }
            rows.view = loom
            rows.referencePresentation = presentation
            let ids = rows.update(entries)
            target?.published = ids.count
            if legacyDocument != nil {
                update(["ready": true, "loading": false, "wallpaper": .bool(presentation.bubbled), "rows": .list(ids)])
            } else {
                update(["ready": true, "query": "", "hasHistory": true, "hasSearchResult": false, "isEmbeddedInProfile": false, "bubbled": .bool(presentation.bubbled), "rows": .list(ids)])
            }
            return {}
        }
        var base = environment.tracksTheme ? environment.refreshTheme() : environment.context
        var libraries = base.libraries.merged(with: saved)
        if let drawn = rows.drawnLibraries { libraries = libraries.merged(with: drawn) }
        base.libraries = libraries
        let view = NSView(frame: size.bounds)
        self.view = view
        let loom = LoomView(document: document, context: base, frame: size.bounds, media: rows.media, trust: .app, startsSources: false, hostTextRegistry: rows.hostTextRegistry)
        loom.autoresizingMask = [.width, .height]
        loom.mediaMeasure = rows.measure
        self.loom = loom
        target.loom = loom
        self.target = target
        view.addSubview(loom)
        if presentation.bubbled {
            var wallpaperTheme = loom.theme
            switch presentation.backgroundMode {
            case let .color(color):
                wallpaperTheme.wallpaper = .color(color.cgColor)
            case let .gradient(colors, rotation):
                wallpaperTheme.wallpaper = .gradient(colors.map(\.cgColor), rotation: CGFloat(rotation ?? 0))
            case let .background(image, intensity, colors, rotation, _):
                wallpaperTheme.wallpaper = image.cgImage(forProposedRect: nil, context: nil, hints: nil).map {
                    .pattern($0, size: image.size, colors: (colors ?? []).map(\.cgColor), intensity: CGFloat(intensity ?? 50), rotation: CGFloat(rotation ?? 0))
                }
            case .plain, .tiled:
                wallpaperTheme.wallpaper = nil
            }
            wallpaperTheme.wallpaperProvider = nil
            loom.theme = wallpaperTheme
        }
        loom.startSources()
    }

    public var publishedRows: Int { target?.published ?? 0 }
    public var drawnRows: Int { rows.drawnRegisteredCount }
    public var hostedRows: Int { rows.drawnRealizedCount - rows.drawnRegisteredCount }

    public func scroll(by dy: CGFloat) {
        guard let scroll = loom.firstScroll() else { return }
        loom.scroll(scroll, by: dy)
    }
}

private final class ChatSavedRowsProbeWindow: Window {
    var cursor: NSPoint = .zero
    override var mouseLocationOutsideOfEventStream: NSPoint { cursor }
}

extension ChatSavedRowsLoomBench {
    public func selectionProbe() -> String {
        guard let original = view.window, let superview = view.superview else { return "selection probe: no window" }
        let window = ChatSavedRowsProbeWindow(contentRect: original.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        let frame = view.frame
        let host = NSView(frame: window.contentView?.bounds ?? frame)
        window.contentView = host
        view.removeFromSuperview()
        view.frame = host.bounds
        host.addSubview(view)
        window.orderFrontRegardless()
        window.displayIfNeeded()
        loom.updateNow()
        defer {
            view.removeFromSuperview()
            view.frame = frame
            superview.addSubview(view)
            window.orderOut(nil)
        }
        let select = ChatSelectText(source: rows)
        select.initializeHandlers(for: window, chatInteraction: rows.interaction)
        defer { select.removeHandlers(for: window) }
        let probes = rows.drawnProbeRows()
        guard let document = rows.selectionDocumentView, probes.count >= 3 else { return "selection probe: rows=\(probes.count)" }
        var hits = 0
        var multiselect = 0
        var texts = 0
        for probe in probes {
            let point = NSMakePoint(probe.window.midX, probe.window.midY)
            let row = rows.selectionRow(at: document.convert(point, from: nil))
            if row == probe.index { hits += 1 }
            if rows.selectionCanMultiselect(at: probe.index, location: point) { multiselect += 1 }
            if rows.selectionDrawnText(at: probe.index) != nil { texts += 1 }
        }
        func drag(from start: NSPoint, to end: NSPoint) -> String {
            selectManager.removeAll()
            func send(_ type: NSEvent.EventType, _ point: NSPoint) {
                window.cursor = point
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
                window.sendEvent(event)
            }
            send(.leftMouseDown, start)
            for step in 1 ... 12 {
                let t = CGFloat(step) / 12
                send(.leftMouseDragged, NSMakePoint(start.x + (end.x - start.x) * t, start.y + (end.y - start.y) * t))
            }
            let selected = selectManager.selectedText.string
            send(.leftMouseUp, end)
            selectManager.removeAll()
            return selected
        }
        let single = drag(from: NSMakePoint(probes[0].window.minX + 1, probes[0].window.midY), to: NSMakePoint(probes[0].window.maxX - 1, probes[0].window.midY))
        let multi = drag(from: NSMakePoint(probes[0].window.minX + 1, probes[0].window.midY), to: NSMakePoint(probes[2].window.maxX - 1, probes[2].window.midY))
        var rightClicks = 0
        for probe in probes.prefix(6) {
            let point = NSMakePoint(probe.window.midX, probe.window.midY)
            window.cursor = point
            if let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
               rows.selectionHandle(event) { rightClicks += 1 }
        }
        var menus: [Int] = []
        let disposable = DisposableSet()
        for probe in probes.prefix(6) {
            disposable.add((probe.actions.menuItems(probe.rowWidth, probe.local) |> take(1)).start(next: { menus.append($0.count) }))
        }
        let deadline = Date().addingTimeInterval(2)
        while menus.count < min(6, probes.count), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        disposable.dispose()
        func short(_ text: String) -> String { text.prefix(70).replacingOccurrences(of: "\n", with: "|") }
        return "selection probe rows=\(probes.count) hits=\(hits) multiselect=\(multiselect) texts=\(texts) single=[\(short(single))] multi=\(multi.split(separator: "\n").count) lines [\(short(multi))] rightClicks=\(rightClicks) menus=\(menus)"
    }
}
#endif
