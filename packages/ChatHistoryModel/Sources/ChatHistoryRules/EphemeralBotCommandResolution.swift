import Foundation
import Postbox
import TelegramCore

public struct ResolvedEphemeralBotCommand {
    public let botPeerId: PeerId
    public let commandLength: Int

    public func apply(to messages: [EnqueueMessage]) -> [EnqueueMessage] {
        messages.enumerated().map { index, message in
            guard case .message = message else { return message }
            return message.withUpdatedAttributes { attributes in
                var attributes = attributes
                if index == 0, commandLength > 0 {
                    let commandEntity = MessageTextEntity(range: 0 ..< commandLength, type: .BotCommand)
                    if let attrIndex = attributes.firstIndex(where: { $0 is TextEntitiesMessageAttribute }),
                       let attribute = attributes[attrIndex] as? TextEntitiesMessageAttribute {
                        if !attribute.entities.contains(commandEntity) {
                            let entities = (attribute.entities + [commandEntity]).sorted {
                                $0.range.lowerBound != $1.range.lowerBound ? $0.range.lowerBound < $1.range.lowerBound : $0.range.upperBound > $1.range.upperBound
                            }
                            attributes[attrIndex] = TextEntitiesMessageAttribute(entities: entities)
                        }
                    } else {
                        attributes.append(TextEntitiesMessageAttribute(entities: [commandEntity]))
                    }
                }
                attributes.append(EphemeralOutgoingMessageAttribute(botPeerId: botPeerId, randomId: 0, state: .sending))
                return attributes
            }
        }
    }
}

private struct ParsedBotCommandToken {
    let command: String
    let botAddressName: String?
    let length: Int
}

private func isBotCommandScalar(_ value: unichar) -> Bool {
    (48 ... 57).contains(value) || (65 ... 90).contains(value) || (97 ... 122).contains(value) || value == 95
}

private func parseFirstBotCommandToken(_ text: String) -> ParsedBotCommandToken? {
    let text = text as NSString
    guard text.length >= 2, text.character(at: 0) == 47 else { return nil }
    var index = 1
    func consumeIdentifier() -> String? {
        let start = index
        while index < text.length, isBotCommandScalar(text.character(at: index)) { index += 1 }
        return index > start ? text.substring(with: NSRange(location: start, length: index - start)) : nil
    }
    guard let command = consumeIdentifier() else { return nil }
    var botAddressName: String?
    if index < text.length, text.character(at: index) == 64 {
        index += 1
        guard let address = consumeIdentifier() else { return nil }
        botAddressName = address
    }
    if index < text.length {
        guard let scalar = UnicodeScalar(Int(text.character(at: index))), CharacterSet.whitespacesAndNewlines.contains(scalar) else { return nil }
    }
    return ParsedBotCommandToken(command: command, botAddressName: botAddressName, length: index)
}

public func mayContainTypedEphemeralBotCommand(_ text: String) -> Bool {
    parseFirstBotCommandToken(text) != nil
}

public func ephemeralBotCommand(botPeerId: PeerId, text: String) -> ResolvedEphemeralBotCommand {
    ResolvedEphemeralBotCommand(botPeerId: botPeerId, commandLength: parseFirstBotCommandToken(text)?.length ?? 0)
}

public func resolveEphemeralBotCommand(text: String, peerCommands: PeerCommands) -> ResolvedEphemeralBotCommand? {
    guard let parsed = parseFirstBotCommandToken(text) else { return nil }
    let matches = peerCommands.commands.filter { command in
        guard command.command.text == parsed.command else { return false }
        return parsed.botAddressName.map { command.peer.addressName?.caseInsensitiveCompare($0) == .orderedSame } ?? true
    }
    guard matches.count == 1, let match = matches.first, match.command.isEphemeral else { return nil }
    return ResolvedEphemeralBotCommand(botPeerId: match.peer.id, commandLength: parsed.length)
}
