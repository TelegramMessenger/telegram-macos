import Cocoa
import HostedRows
import HTMLBubbles

extension ChatLoomHistoryModel: HTMLTwidgetHistory {
    static let installTwidgetResolver: Void = {
        HTMLTwidgetHistories.resolve = { view in
            view.enclosingChatHistoryModel
        }
    }()

    public var twidgetViewportSource: HTMLTwidgetViewportSource { .changes(viewportChanges) }
    public var twidgetViewport: CGRect { clipBounds }
    public var twidgetWindow: NSWindow? { container.window }
    public func twidgetRect(for view: NSView) -> CGRect? {
        guard let document = documentCoordinates, view.window === document.view.window else { return nil }
        return document.rect(fromView: view.convert(view.bounds, to: document.view))
    }
    public var twidgetCount: Int { count }
    public func twidgetVisibleRows(_ inset: CGFloat) -> NSRange { visibleRows(inset) }
    public func twidgetItem(at index: Int) -> HostedRowItem { item(at: index) }
    public func twidgetRect(of item: HostedRowItem) -> CGRect { rectOf(item: item) }
}
