import Foundation
import SwiftSignalKit
import PlatformServices
import ChatCore
import HostedRows
import HTMLBubbles

extension ChatLoomHistoryModel: @retroactive HTMLTwidgetHistory {
    static let installTwidgetResolver: Void = {
        HTMLTwidgetHistories.resolve = { $0.enclosingChatHistoryModel }
    }()

    public var twidgetViewportChanges: Signal<Void, NoError> { viewportChanges }
    public var twidgetViewport: CGRect { clipBounds }
    public var twidgetWindow: PlatformWindow? { container.hostWindow }
    public func twidgetRect(for view: PlatformHost) -> CGRect? {
        guard view.hostWindow === container.hostWindow else { return nil }
        let rect = view.rect(view.bounds, toHost: container)
        return CGRect(x: rect.minX, y: clipBounds.minY + container.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }
    public var twidgetCount: Int { count }
    public func twidgetVisibleRows(_ inset: CGFloat) -> NSRange { visibleRows(inset) }
    public func twidgetItem(at index: Int) -> HostedRowItem { item(at: index) }
    public func twidgetRect(of item: HostedRowItem) -> CGRect { rectOf(item: item) }
}
