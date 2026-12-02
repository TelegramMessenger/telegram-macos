import Cocoa
import InAppSettings
import MessageUtils
import TelegramUtils
import ChatModeTypes
import ColorPalette
import CoreText
import Localization
import PhoneNumberUtils
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

struct ChatCompactContactCard {
    let contact: TelegramMediaContact
    let peer: Peer
    let message: Message
    let color: PeerNameColors.Colors
    let nameString: NSAttributedString
    let phoneString: NSAttributedString?
    let name: ChatHostSelectableText
    let phone: ChatHostSelectableText?
    let actionText: String?
    private let naturalName: ChatHostSelectableText
    private let naturalPhone: ChatHostSelectableText?

    static func handles(_ message: Message) -> Bool {
        message.media.first is TelegramMediaContact
    }

    static func displayName(_ contact: TelegramMediaContact) -> String {
        let name = (contact.firstName + (!contact.firstName.isEmpty ? " " : "") + contact.lastName).trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let phone = formatPhoneNumber(contact.phoneNumber).trimmingCharacters(in: .whitespacesAndNewlines)
        return phone.isEmpty ? L.voiceOver.chatContact : phone
    }

    static func cardPeer(_ contact: TelegramMediaContact, name: String, message: Message) -> Peer {
        if let peerId = contact.peerId, let found = message.peers[peerId] {
            return found
        }
        let nameParts = name.components(separatedBy: " ")
        return TelegramUser(id: contact.peerId ?? PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(0)), accessHash: nil,
                            firstName: nameParts.first ?? name,
                            lastName: nameParts.dropFirst().joined(separator: " "),
                            username: nil, phone: contact.phoneNumber, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                            subscriberCount: nil, verificationIconFileId: nil)
    }

    static func make(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool = true) -> Self? {
        guard let contact = message.media.first as? TelegramMediaContact else { return nil }
        let context = interaction.interactionContext
        let peer = cardPeer(contact, name: displayName(contact), message: message)
        let color = presentation.chat.contactActivity(context.peerNameColors, contactPeer: peer, account: context.account, isIncoming: isIncoming, bubbled: isBubbled)
        return build(contact: contact, message: message, peer: peer, color: color, textColor: presentation.chat.textColor(isIncoming, isBubbled))
    }

    static func build(contact: TelegramMediaContact, message: Message, peer: Peer, color: PeerNameColors.Colors, textColor: NSColor) -> Self? {
        let name = displayName(contact)
        let nameString = NSMutableAttributedString()
        _ = nameString.append(string: name, color: contact.peerId != nil ? color.main : textColor, font: .medium(.text))
        let formattedPhone = formatPhoneNumber(contact.phoneNumber)
        let phoneString = formattedPhone.isEmpty ? nil : NSAttributedString.initialize(string: formattedPhone, color: textColor, font: .normal(.text))
        let actionText: String?
        if contact.peerId != nil {
            actionText = L.chat.contactSendMessage
        } else if contact.vCardData != nil {
            actionText = L.chat.viewContact
        } else {
            actionText = nil
        }
        guard let nameText = line(nameString, interactions: TextViewInteractions(), maxWidth: 10_000) else { return nil }
        var phoneText: ChatHostSelectableText?
        if let phoneString {
            guard let laidOut = line(phoneString, interactions: TextViewInteractions(), maxWidth: 10_000) else { return nil }
            phoneText = laidOut
        }
        return Self(contact: contact, peer: peer, message: message, color: color, nameString: nameString, phoneString: phoneString,
                    name: nameText, phone: phoneText, actionText: actionText, naturalName: nameText, naturalPhone: phoneText)
    }

    private static func line(_ string: NSAttributedString, interactions: TextViewInteractions, maxWidth: CGFloat) -> ChatHostSelectableText? {
        guard let host = ChatCompactTextLayout.body(string, maxWidth: maxWidth, maxLines: 1), host.lines.count == 1 else { return nil }
        return ChatHostSelectableText(host: host, string: string, interactions: interactions, mayItems: false)
    }

    var phoneWidth: CGFloat {
        guard let last = phone?.host.lines.last else { return 0 }
        return CGFloat(CTLineGetTypographicBounds(last, nil, nil, nil))
    }

    func fitted(blockWidth: CGFloat) -> Self? {
        let available = blockWidth - 50
        guard available > 0 else { return nil }
        var fittedName = naturalName
        var fittedPhone = naturalPhone
        if naturalName.layoutSize.width > available {
            guard let truncated = Self.line(nameString, interactions: naturalName.interactions, maxWidth: available) else { return nil }
            fittedName = truncated
        }
        if let naturalPhone, let phoneString, naturalPhone.layoutSize.width > available {
            guard let truncated = Self.line(phoneString, interactions: naturalPhone.interactions, maxWidth: available) else { return nil }
            fittedPhone = truncated
        }
        return Self(contact: contact, peer: peer, message: message, color: color, nameString: nameString, phoneString: phoneString,
                    name: fittedName, phone: fittedPhone, actionText: actionText, naturalName: naturalName, naturalPhone: naturalPhone)
    }

    var contentSize: CGSize {
        CGSize(width: max(name.layoutSize.width, phone?.layoutSize.width ?? 0) + 50 + 20, height: 8 + 40 + (actionText != nil ? 40 : 8))
    }

    func drawn(context: any AccountContextProtocol, scale: CGFloat) -> ChatLoomDrawnContact.Card {
        ChatLoomDrawnContact.Card(peer: peer, message: message, color: color, name: name, phone: phone, actionText: actionText,
                                  hasPeerId: contact.peerId != nil, context: context, scale: scale)
    }
}
