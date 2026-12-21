import Cocoa
import HostedRows

public typealias ChatHistoryViewport = ChatLoomHistoryModel

extension ChatLoomHistoryModel {
    public var pageScrollOffset: CGFloat {
        max(30, (frame.height - contentInsets.top - contentInsets.bottom) * 0.9)
    }

    public func scrollPage(up: Bool) {
        if up {
            scrollUp(offset: pageScrollOffset)
        } else {
            scrollDown(offset: pageScrollOffset)
        }
    }

    public func row(atWindowPoint point: NSPoint) -> Int {
        row(at: documentPoint(fromWindow: point))
    }
}

extension HostedRowItem {
    public var chatHistory: ChatHistoryViewport? {
        return owner as? ChatHistoryViewport
    }
}

extension NSView {
    public var enclosingChatHistoryModel: ChatLoomHistoryModel? {
        var current: NSView? = self
        while let view = current {
            if let model = ChatLoomHistoryModel.owner(of: view) {
                return model
            }
            current = view.superview
        }
        return nil
    }
}
