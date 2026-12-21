import Foundation
import ChatCore

public protocol ChatCompactMediaHostedRow: ChatCompactMediaChromeRow {
    var fullDate: String { get }
    var geometry: ChatCompactMediaGeometry { get }
    var statusLook: ChatHistoryStatus.Look { get }
    var reactionsFrame: CGRect? { get }
}

extension ChatCompactMediaHostedRow {
    public var chromeBubble: CGRect { geometry.bubble }
    public var chromeContent: CGRect { geometry.media }
    public var chromeStamp: CGRect { geometry.stamp }
    public var reactionsFrame: CGRect? { geometry.reactions }
    public func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }
    public var delivery: ChatCompactChrome.Delivery? {
        guard isBubbled else { return nil }
        return ChatCompactChrome.Delivery.make(sending: geometry.sending, failed: geometry.failed, look: statusLook)
    }
}
