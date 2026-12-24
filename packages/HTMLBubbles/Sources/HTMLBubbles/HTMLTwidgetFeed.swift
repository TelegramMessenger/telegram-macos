import Foundation
import HTMLBubblePolicy
import HostedRows
import InputDataUI
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import WidgetRenderXPC
import WidgetSandbox

public protocol HTMLTwidgetRow: AnyObject {
    var htmlTwidgetState: HTMLBubbleState { get }
    var htmlTwidgetAppearance: HTMLBubbleAppearance { get }
    var htmlTwidgetWidth: CGFloat { get }
}

let pauseWhileScrollingKey = "HTMLBubbles.pauseWidgetsWhileScrolling"

public enum HTMLTwidgetViewportSource {
    case changes(Signal<Void, NoError>)
    case control(PlatformBoundsSource)
}

public protocol HTMLTwidgetHistory: AnyObject {
    var twidgetViewportSource: HTMLTwidgetViewportSource { get }
    var twidgetViewport: CGRect { get }
    var twidgetWindow: PlatformWindow? { get }
    func twidgetRect(for view: PlatformHost) -> CGRect?
    var twidgetCount: Int { get }
    func twidgetVisibleRows(_ inset: CGFloat) -> NSRange
    func twidgetItem(at index: Int) -> HostedRowItem
    func twidgetRect(of item: HostedRowItem) -> CGRect
}

public enum HTMLTwidgetHistories {
    public static var resolve: ((PlatformHost) -> HTMLTwidgetHistory?)?
    private static let index = HTMLFeedHistoryIndex()

    public static func anchor(_ history: HTMLTwidgetHistory, at anchor: AnyObject) {
        index.anchor(history, at: anchor)
    }

    static func history(of view: PlatformHost) -> HTMLTwidgetHistory? {
        index.history(of: view, parent: { $0.parentHost }, owner: { $0 as? HTMLTwidgetHistory },
                      isScrollBoundary: { $0 is PlatformScrollBoundary }, fallback: { resolve?($0) })
    }
}

private extension HTMLTwidgetFeedWindow.Rect {
    init(_ rect: CGRect) {
        self.init(x: Double(rect.origin.x), y: Double(rect.origin.y),
                  width: Double(rect.size.width), height: Double(rect.size.height))
    }
}

final class HTMLTwidgetTableSpace: WidgetFeedSpace {
    private weak var table: HTMLTwidgetHistory?
    private let observer: Disposable
    private struct Key: Hashable {
        let table: ObjectIdentifier
        let webKit: Bool
    }
    private static var spaces: [Key: HTMLTwidgetTableSpace] = [:]
    private let feed: WidgetFeed
    private static let webKitFeed: WidgetFeed = {
        let feed = WidgetFeed()
        feed.policy.liveBudget = 8
        feed.policy.keepScreens = 1.5
        feed.policy.prefetchScreens = 0.75
        feed.policy.maxPrefetchScreens = 1.5
        feed.policy.pressureLiveBudget = 4
        feed.policy.pressureKeepScreens = 0.5
        return feed
    }()

    static func feed(for engine: HTMLRenderEngine) -> WidgetFeed {
        return engine == .webKit ? webKitFeed : .shared
    }

    static func space(for table: HTMLTwidgetHistory, engine: HTMLRenderEngine) -> HTMLTwidgetTableSpace {
        let key = Key(table: ObjectIdentifier(table), webKit: engine == .webKit)
        if let space = spaces[key], space.table === table {
            return space
        }
        spaces = spaces.filter { $0.value.table != nil }
        let space = HTMLTwidgetTableSpace(table, engine: engine)
        spaces[key] = space
        space.feed.policy.pauseVelocity = UserDefaults.standard.bool(forKey: pauseWhileScrollingKey) ? 900 : 0
        watchMemoryPressure(for: engine)
        space.feed.attach(space)
        return space
    }

    private static var pressure: [Bool: PlatformObservation] = [:]

    private static func watchMemoryPressure(for engine: HTMLRenderEngine) {
        guard pressure[engine == .webKit] == nil else { return }
        pressure[engine == .webKit] = Platform.current.memoryPressure.observe(on: .main) { [feed = feed(for: engine)] in
            feed.memoryPressure(critical: $0 == .critical)
        }
    }

    private init(_ table: HTMLTwidgetHistory, engine: HTMLRenderEngine) {
        self.feed = Self.feed(for: engine)
        self.table = table
        switch table.twidgetViewportSource {
        case let .changes(changes):
            observer = changes.start(next: { [feed] _ in feed.setNeedsUpdate() })
        case let .control(control):
            let observation = control.observeOwnBounds { [feed] in feed.setNeedsUpdate() }
            observer = ActionDisposable { observation.cancel() }
        }
    }

    deinit { observer.dispose() }

    var feedViewport: CGRect {
        return table?.twidgetViewport ?? CGRect()
    }

    var feedOnScreen: Bool {
        table?.twidgetWindow?.isExposed == true
    }

    func feedSlots(in rect: CGRect) -> [WidgetFeedSlot] {
        guard let table else { return [] }
        let rows = HTMLTwidgetFeedWindow.rows(in: .init(rect), viewport: .init(table.twidgetViewport), count: table.twidgetCount) {
            table.twidgetVisibleRows(CGFloat($0))
        }
        var slots: [WidgetFeedSlot] = []
        for index in rows {
            let item = table.twidgetItem(at: index)
            guard let row = item as? HTMLTwidgetRow else { continue }
            let state = row.htmlTwidgetState
            guard Self.feed(for: state.engine) === feed, !state.twidgetShown(outside: table) else { continue }
            if let slot = state.twidgetSlot(appearance: row.htmlTwidgetAppearance, width: row.htmlTwidgetWidth, locate: { [weak item, weak table, weak state] in
                guard let item, let table else {
                    return nil
                }
                if let rect = state?.twidgetAttachedRect(in: table) {
                    return rect
                }
                let rect = table.twidgetRect(of: item)
                return HTMLTwidgetFeedWindow.Rect(rect).isEmpty ? nil : rect
            }) {
                slot.space = self
                slots.append(slot)
            }
        }
        return slots
    }
}

typealias HTMLTwidgetSnapshot = PlatformBitmapSnapshot

extension HTMLTwidgetSnapshot {
    static func capture(_ source: PlatformBitmapSnapshotSource) -> (snapshot: AnyObject, bytes: Int)? {
        source.frozenBitmap.map { ($0, $0.byteCount) }
    }
}

final class TwidgetUnavailableRenderer: Renderer, ParsedMessageRenderer, TwidgetRendering {
    static let height = HTMLBubbleView.placeholderHeight

    var onMessage: ((String) -> Void)?
    var onParsedMessage: ((_ message: [String: Any], _ encoded: [String: String]) -> Void)?
    var onDiag: ((String, String) -> Void)?
    var preparesOffscreen = false
    var keepsTilesWhileHidden = false
    var colorMatrix: [Double]?
    var resizeAnchor: WidgetResizeAnchor?
    var selectedText: String? { return nil }
    var onTextSelectionChange: ((Bool) -> Void)?
    var selectionColor: PlatformColor = PlatformColor(red: 0, green: 0, blue: 0, alpha: 0)
    var stats: (frames: Int, update: Double, draw: Double, composited: Int) { return (0, 0, 0, 0) }

    private let screen: LoomEmbeddedScreen?
    let view: NSView
    private var destroyed = false

    init(width: CGFloat) {
        let frame = NSRect(x: 0, y: 0, width: max(width, 1), height: Self.height)
        let screen = HTMLBubbleView.makeScreen(frame: frame, placeholder: true)
        self.screen = screen
        self.view = screen?.view ?? NSView(frame: frame)
    }

    func load() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.destroyed else {
                return
            }
            self.deliver(["type": "ready"])
            self.deliver(["type": "size", "height": Int(TwidgetUnavailableRenderer.height), "painted": true])
        }
    }

    func send(_ json: String) {
        let maximumBytes = 64 * 1024
        guard !destroyed, json.utf8.count <= maximumBytes,
              case let .record(message)? = LoomJSON.decodeUTF8(Data(json.utf8), maxBytes: maximumBytes, maxNodes: 8_192),
              message["type"]?.asString == "query", case let .int(id)? = message["qid"] else {
            return
        }
        deliver(["type": "result", "qid": id, "result": NSNull()], encoded: ["result": "null"])
    }

    private func deliver(_ message: [String: Any], encoded: [String: String] = [:]) {
        onParsedMessage?(message, encoded)
    }

    func setTheme(_ theme: String) {}

    func evaluate(_ script: String, completion: @escaping (String?) -> Void) {
        completion(nil)
    }

    func destroy() {
        destroyed = true
        onMessage = nil
        onParsedMessage = nil
        onDiag = nil
    }

    func setVisible(_ visible: Bool) {}

    func clearTextSelection() {}

    func containsHorizontalScrollRegion(at point: CGPoint) -> Bool {
        return false
    }

    func captureSnapshot() -> (snapshot: AnyObject, bytes: Int)? {
        return nil
    }
}

protocol TwidgetRendering: AnyObject {
    var view: NSView { get }
    var preparesOffscreen: Bool { get set }
    var keepsTilesWhileHidden: Bool { get set }
    var resizeAnchor: WidgetResizeAnchor? { get set }
    var selectedText: String? { get }
    var onTextSelectionChange: ((Bool) -> Void)? { get set }
    var selectionColor: PlatformColor { get set }
    var colorMatrix: [Double]? { get set }
    var stats: (frames: Int, update: Double, draw: Double, composited: Int) { get }
    func setVisible(_ visible: Bool)
    func clearTextSelection()
    func containsHorizontalScrollRegion(at point: CGPoint) -> Bool
    func captureSnapshot() -> (snapshot: AnyObject, bytes: Int)?
}

extension RemoteWidgetRenderer: TwidgetRendering {
    var selectionColor: PlatformColor {
        get { textSelectionColor }
        set { textSelectionColor = newValue }
    }
    var stats: (frames: Int, update: Double, draw: Double, composited: Int) {
        return (framesShown, 0, 0, 0)
    }

    func captureSnapshot() -> (snapshot: AnyObject, bytes: Int)? {
        return snapshot().flatMap { HTMLTwidgetSnapshot.capture($0) }
    }
}
