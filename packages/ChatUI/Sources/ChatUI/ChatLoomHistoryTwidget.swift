import Cocoa
import HostedRows
import TGUIKit
import HTMLBubbles

extension ChatLoomHistoryModel: HTMLTwidgetHistory {
    static let installTwidgetResolver: Void = {
        HTMLTwidgetHistories.resolve = { view in
            view.enclosingChatHistoryModel
        }
    }()

    var twidgetClip: NSView { clipProxy }
    var twidgetViewport: CGRect { clipBounds }
    var twidgetWindow: NSWindow? { container.window }
    var twidgetDocument: NSView? { documentContainer }
    var twidgetCount: Int { count }
    func twidgetVisibleRows(_ inset: CGFloat) -> NSRange { visibleRows(inset) }
    func twidgetItem(at index: Int) -> HostedRowItem { item(at: index) }
    func twidgetRect(of item: HostedRowItem) -> CGRect { rectOf(item: item) }
}
