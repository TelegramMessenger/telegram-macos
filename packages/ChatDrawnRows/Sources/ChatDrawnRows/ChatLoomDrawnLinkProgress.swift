import Foundation
import ChatCore
import LinkProgressHit
import LoomCore
import LoomUI
import TelegramTheme
import PlatformServices

public enum ChatLoomDrawnLinkProgress {
    public enum Part: Equatable {
        case text(CGRect, color: PlatformColor)
        case block(CGRect, color: PlatformColor)
        case button(CGRect, color: PlatformColor)
    }

    public static var motion: Bool {
        !Platform.current.accessibility.reduceMotion
    }

    public static func value(_ part: Part, motion: Bool) -> Value? {
        switch part {
        case let .text(frame, color), let .block(frame, color), let .button(frame, color):
            guard ChatLoomDrawnRecord.validRect(frame), case let .record(rect) = ChatLoomDrawnRecord.rect(frame) else { return nil }
            return .record(rect.merging(["tint": ChatLoomDrawnRecord.color(color), "m": .bool(motion)]))
        }
    }

    static func textPart(_ text: ChatLoomDrawnRowInteraction.HoverText, range: NSRange, hit: CGRect, item: any ChatHistoryMessageRow) -> Part {
        let color = text.layout.value.color(at: range.location)
        return .text(text.outer(hit), color: color ?? item.presentation.chat.bubble(item.isIncoming, item.isBubbled).link)
    }

    static func anchorPart(_ target: ChatLoomDrawnRowTarget, local: CGPoint, pressed: CGPoint) -> Part? {
        guard let hit = LinkProgressHit.resolve(target.anchors, local: local, pressed: pressed) else { return nil }
        let item = target.item
        switch hit {
        case let .block(frame):
            guard let message = item.message else { return nil }
            let color = item.presentation.chat.webPreviewActivity(item.context.peerNameColors, message: message, account: item.context.account, bubbled: item.isBubbled).main
            return .block(frame, color: color)
        case let .button(frame):
            let presentation = item.presentation
            return .button(frame, color: presentation.controllerBackgroundMode.hasWallpaper ? presentation.chatServiceItemTextColor : presentation.colors.text)
        }
    }

    static func regionPart(_ region: ChatLoomTextBubble.Region, target: ChatLoomDrawnRowTarget) -> Part? {
        guard region == .reply, let frame = target.regions.last(where: { $0.region == .reply })?.frame,
              let reply = target.item.compactReply else { return nil }
        return .block(frame, color: reply.model.presentation.colors.main)
    }
}
