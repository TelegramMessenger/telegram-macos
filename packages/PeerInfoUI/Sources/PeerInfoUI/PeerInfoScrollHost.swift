import Cocoa
import HostedRows
import TGUIKit

enum PeerInfoLiveScrollPhase {
    case began
    case changed
    case ended
}

protocol PeerInfoScrollHost: InteractionContentViewProtocol {
    var peerInfoHostView: NSView { get }
    var peerInfoViewportHeight: CGFloat { get }
    var peerInfoScrollTop: CGFloat { get }
    var documentOffset: NSPoint { get }
    var liveDocumentOffset: NSPoint { get }
    var liveScrolling: Bool { get }
    var verticalScrollElasticity: NSScrollView.Elasticity { get set }
    var lastItem: HostedRowItem? { get }
    func scrollWheel(with event: NSEvent)
    func addScroll(listener: TableScrollListener)
    func removeScroll(listener: TableScrollListener)
    func rectOf(item: HostedRowItem) -> NSRect
    func rectOf(index: Int) -> NSRect
    func item(stableId: AnyHashable) -> HostedRowItem?
    func optionalItem(at: Int) -> HostedRowItem?
    func enumerateItems(with callback: (HostedRowItem) -> Bool)
    func enumerateVisibleViews(with callback: (HostedRowView) -> Void, force: Bool)
    func peerInfoReload(row: Int, animated: Bool)
    func peerInfoScroll(to state: TableScrollState, toVisible: Bool, completion: @escaping (Bool) -> Void)
    func peerInfoScroll(toY y: CGFloat)
    func peerInfoObserveLiveScroll(_ handler: @escaping (PeerInfoLiveScrollPhase) -> Void) -> () -> Void
    func peerInfoObserveViewport(_ handler: @escaping () -> Void) -> () -> Void
    func peerInfoShowMenu(for item: HostedRowItem, event: NSEvent)
}

extension PeerInfoScrollHost {
    func peerInfoScroll(to state: TableScrollState) {
        peerInfoScroll(to: state, toVisible: false, completion: { _ in })
    }

    func peerInfoReveal(_ rect: NSRect, from view: NSView) {
        let host = peerInfoHostView
        let target = host.convert(rect, from: view)
        let viewport = host.bounds
        let delta: CGFloat
        if target.height > viewport.height || target.minY < viewport.minY {
            delta = target.minY - viewport.minY
        } else if target.maxY > viewport.maxY {
            delta = target.maxY - viewport.maxY
        } else {
            return
        }
        peerInfoScroll(toY: liveDocumentOffset.y + delta)
    }
}

protocol PeerInfoMediaPaneRow: AnyObject {
    var isMediaVisible: Bool { get }
    var controller: any PeerMediaProfileBlock { get }
}

extension HostedRowItem {
    var scrollHost: PeerInfoScrollHost? {
        owner as? PeerInfoScrollHost
    }
}

final class PeerInfoTransition {
    let deleted: [Int]
    let inserted: [(Int, HostedRowItem)]
    let updated: [(Int, HostedRowItem)]
    let animated: Bool

    init(deleted: [Int], inserted: [(Int, HostedRowItem)], updated: [(Int, HostedRowItem)], animated: Bool = false) {
        self.deleted = deleted
        self.inserted = inserted
        self.updated = updated
        self.animated = animated
    }
}
