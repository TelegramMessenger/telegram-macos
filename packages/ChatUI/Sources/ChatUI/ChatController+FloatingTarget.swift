import Cocoa
import TGUIKit
import Postbox

public struct ChatFloatingMessageTarget {
    public let message: Message
    public let rect: NSRect
    public let view: NSView
    public let cornerRadius: CGFloat
    public let behind: NSView?
    public let makeShape: (() -> CALayer?)?
}

extension ChatController {
    public func floatingMessageTarget(atWindowPoint windowPoint: NSPoint) -> ChatFloatingMessageTarget? {
        guard isLoaded(), mode.customChatContents == nil, view.window != nil else {
            return nil
        }
        let table = genericView.tableView
        guard table.bounds.contains(table.convert(windowPoint, from: nil)) else {
            return nil
        }
        let row = table.row(at: table.clipView.convert(windowPoint, from: nil))
        guard row >= 0, row < table.count, let item = table.item(at: row) as? ChatRowItem, let message = item.messages.last ?? item.message, let rowView = table.viewNecessary(at: row) as? ChatRowView else {
            return nil
        }
        if item.isBubbled, item.hasBubble, rowView.bubbleView.superview != nil, rowView.bubbleView.frame.width > 0 {
            let bubble = rowView.bubbleView
            let rect = bubble.convert(bubble.bounds, to: nil)
            guard rect.insetBy(dx: -8, dy: -12).contains(windowPoint) else {
                return nil
            }
            return ChatFloatingMessageTarget(message: message, rect: rect, view: rowView, cornerRadius: 16, behind: bubble, makeShape: { [weak bubble] in
                return bubble?.makeShapeLayer()
            })
        }
        let content = rowView.contentView
        guard let inner = content.superview, content.frame.width > 0, content.frame.height > 0 else {
            return nil
        }
        var local = content.frame
        let right = rowView.rightFrame(item)
        if right.width > 0, right.height > 0 {
            local = local.union(right)
        }
        let reactions = rowView.reactionsRect(item)
        if reactions.width > 0, reactions.height > 0 {
            local = local.union(reactions)
        }
        for caption in rowView.captionViews where !caption.view.isHidden && caption.view.superview === inner {
            local = local.union(caption.view.frame)
        }
        local = local.insetBy(dx: -6, dy: -6).intersection(inner.bounds)
        guard local.width > 0, local.height > 0 else {
            return nil
        }
        let rect = inner.convert(local, to: nil)
        guard rect.insetBy(dx: -8, dy: -12).contains(windowPoint) else {
            return nil
        }
        return ChatFloatingMessageTarget(message: message, rect: rect, view: rowView, cornerRadius: 14, behind: nil, makeShape: nil)
    }
}
