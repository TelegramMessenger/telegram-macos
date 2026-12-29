import Foundation
import ChatCore
import ChatModeTypes
import ColorPalette
import LoomCore; import LoomUI; import PlatformServices
import TelegramHelpers
import TelegramContext
import TelegramCore
import TelegramTheme
import InputView

struct ChatCompactContactCard {
    let contact: TelegramMediaContact
    let peer: EngineRawPeer
    let message: EngineRawMessage
    let color: PeerNameColors.Colors
    let nameString: ChatTextSpans
    let phoneString: ChatTextSpans?
    let name: ChatHostSelectableText
    let phone: ChatHostSelectableText?
    let actionText: String?
    private let naturalName: ChatHostSelectableText
    private let naturalPhone: ChatHostSelectableText?
    private let actionWidth: CGFloat
    private let naturalActionWidth: CGFloat

    static func handles(_ message: EngineRawMessage) -> Bool {
        message.media.first is TelegramMediaContact
    }

    static func displayName(_ contact: TelegramMediaContact) -> String {
        let name = (contact.firstName + (!contact.firstName.isEmpty ? " " : "") + contact.lastName).trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let phone = formatPhoneNumber(contact.phoneNumber).trimmingCharacters(in: .whitespacesAndNewlines)
        return phone.isEmpty ? L.voiceOver.chatContact : phone
    }

    static func cardPeer(_ contact: TelegramMediaContact, name: String, message: EngineRawMessage) -> EngineRawPeer {
        if let peerId = contact.peerId, let found = message.peers[peerId] {
            return found
        }
        let nameParts = name.components(separatedBy: " ")
        return TelegramUser(id: contact.peerId ?? EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(0)), accessHash: nil,
                            firstName: nameParts.first ?? name,
                            lastName: nameParts.dropFirst().joined(separator: " "),
                            username: nil, phone: contact.phoneNumber, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                            subscriberCount: nil, verificationIconFileId: nil)
    }

    static func make(_ message: EngineRawMessage, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool = true) -> Self? {
        guard let contact = message.media.first as? TelegramMediaContact else { return nil }
        let context = interaction.interactionContext
        let peer = cardPeer(contact, name: displayName(contact), message: message)
        let color = presentation.chat.peerActivity(context.peerNameColors, peer: peer, incoming: isIncoming, bubbled: isBubbled)
        return build(contact: contact, message: message, peer: peer, color: color, textColor: presentation.chat.bubble(isIncoming, isBubbled).text)
    }

    static func build(contact: TelegramMediaContact, message: EngineRawMessage, peer: EngineRawPeer, color: PeerNameColors.Colors, textColor: PlatformColor) -> Self? {
        let name = displayName(contact)
        let nameString = ChatTextSpans(name, color: contact.peerId != nil ? color.main : textColor, font: .medium(.text))
        let formattedPhone = formatPhoneNumber(contact.phoneNumber)
        let phoneString = formattedPhone.isEmpty ? nil : ChatTextSpans(formattedPhone, color: textColor, font: .normal(.text))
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
        let actionWidth = actionText.map {
            ChatLoomDrawnContact.actionLayout($0, color: color.main).layoutSize.width + ChatLoomDrawnContact.actionInset * 2
        } ?? 0
        return Self(contact: contact, peer: peer, message: message, color: color, nameString: nameString, phoneString: phoneString,
                    name: nameText, phone: phoneText, actionText: actionText, naturalName: nameText, naturalPhone: phoneText,
                    actionWidth: actionWidth, naturalActionWidth: actionWidth)
    }

    private static func line(_ source: ChatTextSpans, interactions: TextViewInteractions, maxWidth: CGFloat) -> ChatHostSelectableText? {
        ChatHostSelectableText(source, width: maxWidth, lines: 1, interactions: interactions)
    }

    var phoneWidth: CGFloat {
        guard let last = phone?.host.lines.last else { return 0 }
        return last.width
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
                    name: fittedName, phone: fittedPhone, actionText: actionText, naturalName: naturalName, naturalPhone: naturalPhone,
                    actionWidth: min(naturalActionWidth, blockWidth), naturalActionWidth: naturalActionWidth)
    }

    var contentSize: CGSize {
        CGSize(width: max(max(name.layoutSize.width, phone?.layoutSize.width ?? 0) + 50 + 20, actionWidth),
               height: 8 + 40 + (actionText != nil ? 40 : 8))
    }

    func drawn(context: any AccountContextProtocol, scale _: CGFloat) -> ChatLoomDrawnContact.Card {
        ChatLoomDrawnContact.Card(peer: peer, message: message, color: color, name: name, phone: phone, actionText: actionText,
                                  hasPeerId: contact.peerId != nil, context: context)
    }
}
