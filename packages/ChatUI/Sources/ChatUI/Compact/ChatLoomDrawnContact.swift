import PlatformServices
import InlineStickerLayer
import LoomUI
import ColorPalette
import Foundation; import InputTextView
import TelegramContext
import Colors
import TelegramCore

enum ChatLoomDrawnContact {
    static let avatarFrame = CGRect(x: 10, y: 8, width: 40, height: 40)
    static let textX: CGFloat = 60
    static let actionHeight: CGFloat = 30
    static let actionInset: CGFloat = 10
    private static let actionLayouts = MemoryCache<String, TelegramTextLayout>(maximumCount: 64)

    struct Card {
        let peer: EngineRawPeer
        let message: EngineRawMessage
        let color: PeerNameColors.Colors
        let name: ChatDrawnSelectableText
        let phone: ChatDrawnSelectableText?
        let actionText: String?
        let hasPeerId: Bool
        let context: any AccountContextProtocol
    }

    static func actionLayout(_ text: String, color: PlatformColor, maxWidth: CGFloat = .greatestFiniteMagnitude) -> TelegramTextLayout {
        actionLayouts.value("\(text)|\(color.argb)|\(System.backingScale)|\(maxWidth)") {
            TelegramTextLayout(LoomCoreTextBackend.Label(text, font: .medium(.text), color: color.cgColor), width: maxWidth, lineLimit: 1, alignment: .center)
        }
    }

    static func draw(_ card: Card, size: CGSize, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let origin = chrome.content.origin
        let container = CGRect(origin: origin, size: size)
        guard ChatLoomDrawnChrome.valid(container) else { return nil }
        let color = card.color
        guard let bar = ChatLoomReplyBar(colors: color, frame: CGRect(x: 0, y: 0, width: 3, height: size.height)) else { return nil }
        var box = ChatLoomDrawnElement.barBox("contactBox", container, color: color.main.withAlphaComponent(color.main.alphaComponent * 0.1), radius: .cornerRadius, bar: bar)
        if chrome.families.contains(.listMode) { box.continuous = false }
        guard chrome.element(box) else { return nil }

        let avatar = avatarFrame.offsetBy(dx: origin.x, dy: origin.y)
        let avatarName = ChatLoomDrawnRichImages.avatar(card.peer, token: ChatLoomDrawnRichImages.token("contact", card.message, card.peer), font: .avatar(.title))
        guard chrome.element(.source("contactAvatar", avatarName, avatar, mode: "stretch")) else { return nil }
        if let pattern = card.peer.backgroundEmojiId {
            guard chrome.element(ChatLoomDrawnWebpageMedia.patternElement("contactPattern", fileId: pattern, start: CGPoint(x: origin.x + size.width, y: origin.y), color: color.main, context: card.context)) else { return nil }
        }

        let namePoint = CGPoint(x: origin.x + textX, y: avatar.minY + 3)
        guard let body = chrome.body(card.name, at: namePoint) else { return nil }
        if let phone = card.phone {
            let phonePoint = CGPoint(x: origin.x + textX, y: namePoint.y + card.name.layoutSize.height + 1)
            guard let phoneFrame = chrome.add("ph", phone, at: phonePoint) else { return nil }
            chrome.text(phone, frame: phoneFrame, selectable: false)
        }

        chrome.anchor("contact", container)
        if let actionText = card.actionText {
            let maxWidth = size.width - actionInset * 2
            var action = actionLayout(actionText, color: color.main)
            if action.layoutSize.width > maxWidth {
                action = actionLayout(actionText, color: color.main, maxWidth: maxWidth)
            }
            let buttonY = avatar.maxY + 8
            if card.hasPeerId {
                let border = CGRect(x: origin.x + actionInset, y: buttonY, width: maxWidth, height: .borderSize)
                guard chrome.element(.rect("contactBorder", border, color: color.main.withAlphaComponent(color.main.alphaComponent * 0.1))) else { return nil }
            }
            let textSize = action.layoutSize
            let textPoint = CGPoint(x: origin.x + round((size.width - textSize.width) / 2), y: buttonY + floor((actionHeight - textSize.height) / 2))
            guard chrome.add("ca", action, at: textPoint) != nil else { return nil }
            chrome.anchor("contact:action", CGRect(x: origin.x, y: buttonY, width: size.width, height: actionHeight))
        }
        return chrome.bubble(body: body, bodyRole: .other, bodySelectable: false)
    }
}
