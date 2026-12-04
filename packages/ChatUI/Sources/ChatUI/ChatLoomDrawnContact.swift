import Cocoa
import ColorPalette
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

enum ChatLoomDrawnContact {
    static let avatarFrame = CGRect(x: 10, y: 8, width: 40, height: 40)
    static let textX: CGFloat = 60
    static let actionHeight: CGFloat = 30
    private static var actionLayouts: [String: TextViewLayout] = [:]

    struct Card {
        let peer: Peer
        let message: Message
        let color: PeerNameColors.Colors
        let name: ChatDrawnSelectableText
        let phone: ChatDrawnSelectableText?
        let actionText: String?
        let hasPeerId: Bool
        let context: any AccountContextProtocol
        let scale: CGFloat
    }

    static func actionLayout(_ text: String, color: NSColor) -> TextViewLayout {
        let key = "\(text)|\(color.argb)|\(System.backingScale)"
        if let cached = actionLayouts[key] { return cached }
        if actionLayouts.count >= 64 { actionLayouts.removeAll(keepingCapacity: true) }
        let layout = TextViewLayout(.initialize(string: text, color: color, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        layout.measure(width: .greatestFiniteMagnitude)
        actionLayouts[key] = layout
        return layout
    }

    static func avatarToken(_ message: Message, peer: Peer) -> String {
        let photo = peer.smallProfileImage?.resource.id.stringRepresentation ?? ""
        return "contact_\(message.id.peerId.toInt64())_\(message.id.namespace)_\(message.id.id)_\(peer.id.toInt64())_\(photo)"
    }

    static func draw(_ card: Card, size: CGSize, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let origin = chrome.content.origin
        let container = CGRect(origin: origin, size: size)
        guard ChatLoomDrawnChrome.valid(container) else { return nil }
        let color = card.color
        guard let bar = ChatLoomReplyBar.image(colors: color, size: NSMakeSize(3, size.height), scale: card.scale) else { return nil }
        var box = ChatLoomDrawnElement.barBox("contactBox", container, color: color.main.withMultipliedAlpha(0.1), radius: .cornerRadius,
                                               bar: bar, barFrame: CGRect(x: 0, y: 0, width: 3, height: size.height))
        if chrome.families.contains(.listMode) { box.continuous = false }
        guard chrome.element(box) else { return nil }

        let avatar = avatarFrame.offsetBy(dx: origin.x, dy: origin.y)
        let avatarName = ChatLoomDrawnRichImages.avatar(card.peer, token: avatarToken(card.message, peer: card.peer), font: .avatar(.title))
        guard chrome.element(.source("contactAvatar", avatarName, avatar, mode: "stretch")) else { return nil }
        if let pattern = card.peer.backgroundEmojiId {
            let elements = ChatLoomDrawnWebpageMedia.patternElements("contactPattern", fileId: pattern, start: CGPoint(x: origin.x + size.width, y: origin.y), color: color.main, context: card.context)
            for element in elements {
                guard chrome.element(element) else { return nil }
            }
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
            let action = actionLayout(actionText, color: color.main)
            let buttonY = avatar.maxY + 8
            if card.hasPeerId {
                let border = CGRect(x: origin.x + 10, y: buttonY, width: size.width - 20, height: .borderSize)
                guard chrome.element(.rect("contactBorder", border, color: color.main.withMultipliedAlpha(0.1))) else { return nil }
            }
            let textSize = action.layoutSize
            let textPoint = CGPoint(x: origin.x + round((size.width - textSize.width) / 2), y: buttonY + floor((actionHeight - textSize.height) / 2))
            guard chrome.add("ca", action, at: textPoint) != nil else { return nil }
            chrome.anchor("contact:action", CGRect(x: origin.x, y: buttonY, width: size.width, height: actionHeight))
        }
        return chrome.bubble(body: body, bodyRole: .other, bodySelectable: false)
    }
}
