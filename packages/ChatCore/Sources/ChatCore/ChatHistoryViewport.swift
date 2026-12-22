import Foundation
import PlatformServices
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
    public var chatHistory: ChatHistoryViewport? { owner as? ChatHistoryViewport }
}

extension PlatformHost {
    public var enclosingChatHistoryModel: ChatLoomHistoryModel? {
        sequence(first: self as PlatformHost, next: { $0.parentHost }).lazy.compactMap { ChatLoomHistoryModel.owner(of: $0) }.first
    }
}
