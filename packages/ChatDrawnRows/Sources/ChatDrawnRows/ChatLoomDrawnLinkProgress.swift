import Foundation
import ChatCore
import LoomCore
import LoomUI
import TelegramTheme
import PlatformServices

public enum ChatLoomDrawnLinkProgress {
    public enum Part: Equatable {
        case text(CGRect, color: String)
        case block(CGRect, color: String)
        case button(CGRect, color: String)
    }

    public static var motion: Bool {
        !Platform.current.accessibility.reduceMotion
    }

    public static func value(_ part: Part, motion: Bool) -> Value? {
        switch part {
        case let .text(frame, color), let .block(frame, color), let .button(frame, color):
            guard ChatLoomDrawnRecord.validRect(frame), case let .record(rect) = ChatLoomDrawnRecord.rect(frame) else { return nil }
            return .record(rect.merging(["tint": .string(color), "m": .bool(motion)]))
        }
    }

    static func textPart(_ text: ChatLoomDrawnRowInteraction.HoverText, range: NSRange, hit: CGRect, item: any ChatHistoryMessageRow) -> Part {
        let color = text.layout.value.color(at: range.location)
        return .text(text.outer(hit), color: ChatLoomTextBubble.color(color ?? item.presentation.chat.bubble(item.isIncoming, item.isBubbled).link))
    }

    static func anchorPart(_ target: ChatLoomDrawnRowTarget, local: CGPoint, pressed: CGPoint) -> Part? {
        guard let anchor = target.anchors.last(where: { $0.frame.contains(local) }), anchor.frame.contains(pressed) else { return nil }
        let item = target.item
        if anchor.id == "webpage" || anchor.id == "webpage:action" || anchor.id == "webpage:media" {
            guard let block = target.anchors.last(where: { $0.id == "webpage" && $0.frame.contains(local) }), let message = item.message else { return nil }
            let color = item.presentation.chat.webPreviewActivity(item.context.peerNameColors, message: message, account: item.context.account, bubbled: item.isBubbled).main
            return .block(block.frame, color: ChatLoomTextBubble.color(color))
        }
        if anchor.id.hasPrefix("markup:") {
            let presentation = item.presentation
            return .button(anchor.frame, color: ChatLoomTextBubble.color(presentation.controllerBackgroundMode.hasWallpaper ? presentation.chatServiceItemTextColor : presentation.colors.text))
        }
        return nil
    }

    static func regionPart(_ region: ChatLoomTextBubble.Region, target: ChatLoomDrawnRowTarget) -> Part? {
        guard region == .reply, let frame = target.regions.last(where: { $0.region == .reply })?.frame,
              let reply = target.item.compactReply else { return nil }
        return .block(frame, color: ChatLoomTextBubble.color(reply.model.presentation.colors.main))
    }
}
