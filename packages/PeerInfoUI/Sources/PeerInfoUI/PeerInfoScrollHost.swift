import Foundation
import HostedRows
import LoomAppKit

extension PeerInfoLoomPage {
    func peerInfoScroll(to state: TableScrollState) {
        peerInfoScroll(to: state, toVisible: false, completion: { _ in })
    }

    func peerInfoReveal(_ target: NSRect) {
        let viewport = bounds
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

extension HostedRowItem {
    var scrollHost: PeerInfoLoomPage? {
        owner as? PeerInfoLoomPage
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
