#if DEBUG || LOOM_BENCH
import Cocoa
import TelegramCore
import Postbox
import TelegramContext
import LoomCore
import LoomUI

public final class ForumSidebarLoomBench {
    private let sidebar: ForumSidebarView

    public var view: NSView { sidebar }

    public init(frame: NSRect, context: any AccountContextProtocol) {
        sidebar = ForumSidebarView(frame: frame, context: context)
    }

    public var applied: Bool {
        sidebar.screen?.loomView?.hasPendingUpdate != true && rowsView?.hasPendingUpdate != true
    }

    public var rowsView: LoomView? { Self.loomView(in: sidebar.rowsContent?.view) }

    public var rowsMounted: Bool { sidebar.rowsContent?.view.window != nil }

    public func set(items: [EngineChatList.Item], selectedThreadId: Int64?, title: String, parentPeer: EngineRenderedPeer) {
        sidebar.set(items: items.map { MonoforumItem(mode: .normal($0)) }, selectedThreadId: selectedThreadId, title: title, peerId: parentPeer.peerId, kind: .forum, parentPeer: parentPeer)
    }

    @discardableResult public func type(_ text: String) -> Bool {
        guard let view = sidebar.screen?.loomView else { return false }
        var field: Element?
        view.runtime.root.forEachDescendant { if $0.style.id == "search" { field = $0 } }
        guard let field, let action = field.style.onChange else { return false }
        view.runtime.perform(action: action, on: field, arguments: [.string(text)])
        view.updateNow()
        return true
    }

    public func cancelSearch() {
        sidebar.cancelSearch()
        sidebar.screen?.loomView?.updateNow()
    }

    @discardableResult public func scroll(by dy: CGFloat) -> Bool {
        guard let rows = rowsView, let scroll = rows.firstScroll() else { return false }
        rows.scroll(scroll, by: dy)
        return true
    }

    public var scrollOffset: CGFloat { rowsView?.firstScroll()?.scrollOffset.y ?? 0 }

    private static func loomView(in view: NSView?) -> LoomView? {
        guard let view else { return nil }
        if let loom = view as? LoomView { return loom }
        for subview in view.subviews {
            if let found = loomView(in: subview) { return found }
        }
        return nil
    }
}
#endif
