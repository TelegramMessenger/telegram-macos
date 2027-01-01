import Foundation
import PlatformServices
import TelegramCallsCore
import Colors
import TelegramCore
import TelegramContext
import TelegramHelpers
import TelegramTheme
import TelegramUtils
import Strings
import InputTextView
import ChatModeTypes
import ChatCore
import InputDataUI
import LoomApp
import LoomTelegram

private let storyStreamLiveBadgeSize: CGSize = generateLiveStreamBadge(fontSize: 7).backingSize

final class StoryStreamRow {
    let id: String
    let message: GroupCallMessagesContext.Message
    let position: Int32?
    let copyText: ChatTextSpans
    let value: Value
    private let registrations: [FrameSourceRegistration]

    fileprivate init(id: String, message: GroupCallMessagesContext.Message, position: Int32?, copyText: ChatTextSpans, fields: [String: Value], registrations: [FrameSourceRegistration]) {
        self.id = id
        self.message = message
        self.position = position
        self.copyText = copyText
        self.value = .record(LoomRecord(fields))
        self.registrations = registrations
    }
}

final class StoryStreamRowFactory {
    private let context: any AccountContextProtocol

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    private func avatar(_ message: GroupCallMessagesContext.Message) -> Value {
        guard let peer = message.author?._asPeer() else { return .record(["n": "", "label": ""]) }
        return .record(["n": .string(LoomPeerAvatars.name(peer.id)), "label": .string(L.voiceOver.commonPhotoOf(peer.displayTitle))])
    }

    private func peerName(_ message: GroupCallMessagesContext.Message) -> String {
        message.author?._asPeer().compactDisplayTitle ?? ""
    }

    private func stars(_ amount: Int64) -> Value {
        .string("\(amount) " + L.voiceOver.commonStars)
    }

    static func isAdmin(_ message: GroupCallMessagesContext.Message) -> Bool {
        message.isFromAdmin && message.paidStars == nil
    }

    func makeRow(_ message: GroupCallMessagesContext.Message, id rowId: String, position: Int32?, preview: Bool = false) -> StoryStreamRow {
        let paidStars = message.paidStars
        let isAdmin = Self.isAdmin(message)

        let (text, entities) = fixingUndefinedEmojies(message.text.isEmpty ? " " : message.text.fullTrimmed.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " "), entities: message.entities)
        let value = ChatMessageEntities.caption(text, entities: entities, context: context, fontSize: 13,
                                                look: darkAppearance, linkColor: darkAppearance.colors.accent)
        let title = peerName(message).prefixWithDots(20, mode: .middle)
        let shown = resolveFormattedDateEntities(text, entities: entities), still = context.isLite(.emoji) || Platform.current.accessibility.reduceMotion
        var registrations: [FrameSourceRegistration] = [], emoji: [String: Value] = [:]
        for case let .CustomEmoji(_, fileId) in shown.entities.map(\.type) where emoji[String(fileId)] == nil {
            guard let frame = EmojiFrames.register(fileId: fileId, context: context) else { continue }
            registrations.append(frame.registration)
            emoji[String(fileId)] = .string(frame.source(.onceEnd, still: still) + ":rate=30:tint")
        }
        let colors = darkAppearance.colors

        func icon(_ id: String, _ name: String, _ size: CGSize) -> Value {
            .record(["id": .string(id), "n": .string(name), "w": .double(size.width), "h": .double(size.height)])
        }
        var fields: [String: Value] = [
            "id": .string(rowId), "kind": "message", "blur": .bool(isAdmin), "spark": .bool(paidStars != nil),
            "bg": .string(paidStars.map { LoomColorHex.clampedSRGB(getStarAmountColorMapping(value: $0).withAlphaComponent(preview ? 1 : 0.6)) } ?? ""),
            "av": avatar(message), "label": .string(peerName(message)), "message": .string(message.text),
            "title": .string(title), "text": .string(shown.text), "entities": storyEntities(shown.text, shown.entities), "emoji": .record(LoomRecord(emoji)),
            "colors": .record(["link": .string(LoomColorHex.clampedSRGB(colors.accent)), "code": .string(LoomColorHex.clampedSRGB(colors.monospacedCode)), "pre": .string(LoomColorHex.clampedSRGB(colors.monospacedPre))]),
            "ink": .string(LoomColorHex.clampedSRGB(darkAppearance.colors.text)), "dim": .string(LoomColorHex.clampedSRGB(darkAppearance.colors.grayText)),
        ]
        if let paidStars {
            fields["stars"] = stars(paidStars)
            let alone = message.text.isEmpty
            fields["price"] = .record(["alone": .bool(alone), "text": .string(alone ? String(paidStars) : paidStars.prettyNumber)])
        }
        if isAdmin {
            fields["live"] = icon("live", StoryStreamImages.liveName, storyStreamLiveBadgeSize)
        }
        if let position {
            fields["rank"] = .string(String(position))
        }
        return StoryStreamRow(id: rowId, message: message, position: position, copyText: value, fields: fields, registrations: registrations)
    }

    func pinned(_ message: GroupCallMessagesContext.Message, id: String, now: Int32) -> Value? {
        guard let amount = message.paidStars else { return nil }
        let color = getStarAmountColorMapping(value: amount)
        let title = peerName(message)
        return .record([
            "id": .string(id), "title": .string(title.prefixWithDots(30)),
            "date": .int(Int(message.date)), "lifetime": .int(Int(message.lifetime)), "now": .int(Int(now)),
            "scale": .double(System.backingScale), "live": .bool(message.id.space == .remote),
            "color": .string(LoomColorHex.clampedSRGB(color.withAlphaComponent(1))), "tint": .string(LoomColorHex.clampedSRGB(color.withAlphaComponent(0.2))),
            "members": .string(LoomColorHex.clampedSRGB(GroupCallTheme.membersColor.withAlphaComponent(0.5))),
            "av": avatar(message), "label": .string(title), "value": stars(amount)
        ])
    }
}
