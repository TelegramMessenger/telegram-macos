import Cocoa
import CoreText
import Localization
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ChatCompactVisibilityBadge {
    static func hasPrivateNamespace(_ message: Message) -> Bool {
        Namespaces.Message.allEphemeral.contains(message.id.namespace) || Namespaces.Message.allWelcomeMessages.contains(message.id.namespace)
    }

    static func allowsReply(_ message: Message, accountPeerId: PeerId) -> Bool {
        guard message.activeEphemeralReplacementMessage == nil else { return false }
        if Namespaces.Message.allEphemeral.contains(message.id.namespace) {
            return message.flags.contains(.Incoming) && ephemeralReplyBotPeerId(message, accountPeerId: accountPeerId) != nil
        }
        return true
    }

    static func title(_ message: Message, incoming: Bool) -> String? {
        let replacement = message.activeEphemeralReplacementMessage != nil
        guard replacement || hasPrivateNamespace(message) else { return nil }
        if incoming || replacement { return L.welcomeMessage.onlyVisibleToYou }

        let recipientId = message.ephemeralOutgoingAttribute?.botPeerId
        let recipient = recipientId.flatMap { message.peers[$0] }
        let name = recipient?.addressName.flatMap { $0.isEmpty ? nil : "@\($0)" } ?? recipient?.compactDisplayTitle ?? "bot"
        return L.welcomeMessage.onlyVisibleTo(name)
    }

    struct Layout {
        private static let horizontalPadding: CGFloat = 5
        private static let spacing: CGFloat = 1
        private static let iconSize: CGFloat = 18
        private let pillHeight: CGFloat
        private let slotHeight: CGFloat

        let text: ChatHostSelectableText?
        let icon: CGImage
        let color: NSColor

        init(title: String, color: NSColor, maxWidth: CGFloat, scale: CGFloat) {
            self.color = color
            self.icon = TelegramThemeHooks.shared.image(.iconEyeOff).precomposed(color, scale: scale)
            let lineFont = NSFont.normal(.text)
            let lineHeight = floor(CTFontGetAscent(lineFont) + CTFontGetDescent(lineFont))
            let baseline = lineHeight - 2 * floor(lineHeight * 0.12)
            let pillHeight = lineHeight + 5
            self.pillHeight = pillHeight
            self.slotHeight = baseline - 3 + pillHeight
            let attributed = NSAttributedString.initialize(string: title, color: color, font: .medium(.short))
            let availableWidth = maxWidth - Self.iconSize - Self.spacing - 2 * Self.horizontalPadding
            self.text = ChatCompactTextLayout.body(attributed, maxWidth: availableWidth, maxLines: 1).map {
                ChatHostSelectableText(host: $0, string: attributed, interactions: TextViewInteractions(), mayItems: false)
            }
        }

        var size: CGSize {
            let textWidth = text.map { ceil($0.layoutSize.width) + Self.spacing } ?? 0
            return CGSize(width: 2 * Self.horizontalPadding + Self.iconSize + textWidth,
                          height: slotHeight)
        }

        func add(frame: CGRect, to chrome: inout ChatLoomDrawnRowChrome) {
            let pill = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: pillHeight)
            chrome.boxes.append(.init(frame: pill, color: color.withAlphaComponent(0.15), radius: pill.height / 2, bar: nil))
            let iconFrame = CGRect(x: pill.minX + Self.horizontalPadding, y: pill.midY - Self.iconSize / 2, width: Self.iconSize, height: Self.iconSize)
            chrome.marks.append(.init(image: icon, frame: iconFrame))
            if let text {
                let origin = CGPoint(x: iconFrame.maxX + Self.spacing, y: pill.midY - text.layoutSize.height / 2 + 0.5)
                chrome.parts.append(.init(suffix: "gb", text: .init(text, drawingSize: text.layoutSize, origin: origin)))
            }
            chrome.regions.append((.guestBadge, pill))
        }
    }
}
