import Cocoa
import HostedRows
import LoomUI
import SwiftSignalKit
import WidgetSandbox

public protocol HTMLTwidgetRow: AnyObject {
    var htmlTwidgetState: HTMLBubbleState { get }
    var htmlTwidgetAppearance: HTMLBubbleAppearance { get }
    var htmlTwidgetWidth: CGFloat { get }
}

let pauseWhileScrollingKey = "HTMLBubbles.pauseWidgetsWhileScrolling"

public enum HTMLTwidgetViewportSource {
    case changes(Signal<Void, NoError>)
    case control(LoomNativeControl)
}

public protocol HTMLTwidgetHistory: AnyObject {
    var twidgetViewportSource: HTMLTwidgetViewportSource { get }
    var twidgetViewport: CGRect { get }
    var twidgetWindow: NSWindow? { get }
    func twidgetRect(for view: NSView) -> CGRect?
    var twidgetCount: Int { get }
    func twidgetVisibleRows(_ inset: CGFloat) -> NSRange
    func twidgetItem(at index: Int) -> HostedRowItem
    func twidgetRect(of item: HostedRowItem) -> CGRect
}

public enum HTMLTwidgetHistories {
    public static var resolve: ((NSView) -> HTMLTwidgetHistory?)?
    private static let anchored = NSMapTable<AnyObject, AnyObject>.weakToWeakObjects()

    public static func anchor(_ history: HTMLTwidgetHistory, at anchor: AnyObject) {
        anchored.setObject(history, forKey: anchor)
    }

    static func history(of view: NSView) -> HTMLTwidgetHistory? {
        if let history = anchored.object(forKey: view) as? HTMLTwidgetHistory {
            return history
        }
        var current = view.superview
        while let ancestor = current {
            if let history = ancestor as? HTMLTwidgetHistory ?? anchored.object(forKey: ancestor) as? HTMLTwidgetHistory {
                return history
            }
            if ancestor is NSScrollView {
                break
            }
            current = ancestor.superview
        }
        return resolve?(view)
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
        space.feed.watchMemoryPressure()
        space.feed.attach(space)
        return space
    }

    private init(_ table: HTMLTwidgetHistory, engine: HTMLRenderEngine) {
        self.feed = Self.feed(for: engine)
        self.table = table
        switch table.twidgetViewportSource {
        case let .changes(changes):
            observer = changes.start(next: { [feed] _ in feed.setNeedsUpdate() })
        case let .control(control):
            let clip = control.view
            clip.postsBoundsChangedNotifications = true
            let token = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [feed] _ in feed.setNeedsUpdate() }
            observer = ActionDisposable { NotificationCenter.default.removeObserver(token) }
        }
    }

    deinit { observer.dispose() }

    var feedViewport: CGRect {
        return table?.twidgetViewport ?? .zero
    }

    var feedOnScreen: Bool {
        guard let window = table?.twidgetWindow else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }

    func feedSlots(in rect: CGRect) -> [WidgetFeedSlot] {
        guard let table = table, table.twidgetCount > 0 else {
            return []
        }
        let viewport = table.twidgetViewport
        let inset = max(0, viewport.minY - rect.minY, rect.maxY - viewport.maxY)
        let range = table.twidgetVisibleRows(inset)
        guard range.location != NSNotFound, range.length > 0 else {
            return []
        }
        var slots: [WidgetFeedSlot] = []
        let end = min(table.twidgetCount, range.location + range.length)
        let start = max(0, range.location)
        guard start < end else { return [] }
        for index in start..<end {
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
                return rect.isEmpty ? nil : rect
            }) {
                slot.space = self
                slots.append(slot)
            }
        }
        return slots
    }
}

final class HTMLTwidgetSnapshot {
    private let tiles: [(frame: CGRect, contents: Any, scale: CGFloat)]

    private init(tiles: [(frame: CGRect, contents: Any, scale: CGFloat)]) {
        self.tiles = tiles
    }

    static func capture(_ view: NSView) -> (snapshot: AnyObject, bytes: Int)? {
        guard let window = view.window, let layer = view.layer else {
            return nil
        }
        CATransaction.lock()
        let layers = (layer.sublayers ?? []).flatMap { $0.delegate == nil ? ($0.sublayers ?? []) : [$0] }.filter { $0.delegate != nil && !($0.delegate is NSView) }
        CATransaction.unlock()
        guard !layers.isEmpty, layers.allSatisfy({ $0.contents != nil }) else {
            return nil
        }
        let scale = window.backingScaleFactor
        let bytes = layers.reduce(0) { $0 + Int($1.bounds.width * scale) * Int($1.bounds.height * scale) * 4 }
        return (HTMLTwidgetSnapshot(tiles: layers.map { ($0.frame, $0.contents!, $0.contentsScale) }), bytes)
    }

    static func capture(_ image: NSImage) -> (snapshot: AnyObject, bytes: Int)? {
        guard image.size.width > 0, image.size.height > 0,
              let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let tile = (CGRect(origin: .zero, size: image.size), bitmap as Any, CGFloat(bitmap.width) / image.size.width)
        return (HTMLTwidgetSnapshot(tiles: [tile]), bitmap.bytesPerRow * bitmap.height)
    }

    func install(in host: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.sublayers?.forEach { $0.removeFromSuperlayer() }
        for tile in tiles {
            let layer = CALayer()
            layer.anchorPoint = .zero
            layer.contentsGravity = .topLeft
            layer.frame = tile.frame
            layer.contentsScale = tile.scale
            layer.contents = tile.contents
            host.addSublayer(layer)
        }
        CATransaction.commit()
    }
}
