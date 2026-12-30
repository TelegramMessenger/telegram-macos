import Foundation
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
import LoomCore
import LoomUI

private let storyStreamCrownSize: CGSize = themeImage(.iconLiveStreamTopCrown).precomposed(PlatformColor.white.withAlphaComponent(0.7)).backingSize
private let storyStreamLiveBadgeSize: CGSize = generateLiveStreamBadge(fontSize: 7).backingSize

final class StoryStreamRow {
    let id: String
    let message: GroupCallMessagesContext.Message
    let position: Int32?
    let copyText: ChatTextSpans
    let value: Value
    fileprivate let stickerNames: [String]

    fileprivate init(id: String, message: GroupCallMessagesContext.Message, position: Int32?, copyText: ChatTextSpans, fields: [String: Value], stickerNames: [String]) {
        self.id = id
        self.message = message
        self.position = position
        self.copyText = copyText
        self.value = .record(LoomRecord(fields))
        self.stickerNames = stickerNames
    }
}

final class StoryStreamRowFactory {
    static let bodyWidth: CGFloat = 200

    private let context: any AccountContextProtocol
    private let registry: LoomHostText
    private let images: StoryStreamImages

    init(context: any AccountContextProtocol, registry: LoomHostText, images: StoryStreamImages) {
        self.context = context
        self.registry = registry
        self.images = images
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
        let content = LoomCaptionContent(value.captionSpans(playOnce: true))

        let title = peerName(message).prefixWithDots(20, mode: .middle)
        let lead = LoomCoreTextBackend.Label((position != nil ? "     " : "") + title, font: .medium(.text), color: darkAppearance.colors.text.cgColor)
        let cutout = CGSize(width: (lead.layout(width: .greatestFiniteMagnitude)?.size.width ?? 0) + 5, height: 20)

        var stickerNames: [String] = []
        let images = self.images
        let body = StoryStreamBodyText(content: content, width: Self.bodyWidth, cutout: isAdmin ? nil : cutout, emojiIdentifier: { index, item, color in
            guard case let .attribute(emoji) = item.source else {
                return nil
            }
            let identifier = images.putSticker("\(rowId):\(index):\(emoji.fileId):\(StoryStreamHex.argb(color))", item: item, color: color)
            stickerNames.append(identifier)
            return identifier
        })

        func icon(_ id: String, _ name: String, _ size: CGSize) -> Value {
            .record(["id": .string(id), "n": .string(name), "w": .double(size.width), "h": .double(size.height)])
        }
        var fields: [String: Value] = [
            "id": .string(rowId), "kind": "message", "blur": .bool(isAdmin), "spark": .bool(paidStars != nil),
            "bg": .string(paidStars.map { StoryStreamHex.rgba(getStarAmountColorMapping(value: $0), alpha: preview ? 1 : 0.6) } ?? ""),
            "av": avatar(message), "label": .string(peerName(message)), "message": .string(message.text),
            "title": .string(title), "ink": .string(StoryStreamHex.rgba(darkAppearance.colors.text)), "dim": .string(StoryStreamHex.rgba(darkAppearance.colors.grayText)),
        ]
        if let layout = body?.layout {
            let generation = registry.register(rowId, layout.withFixedColors())
            fields["body"] = .record(["id": "body", "s": LoomHostText.spans(id: rowId, generation: generation, text: layout.string as String),
                                      "w": .double(layout.size.width), "h": .double(layout.size.height), "lines": .int(layout.lines.count)])
        }
        if let paidStars {
            fields["stars"] = stars(paidStars)
            let alone = message.text.isEmpty
            fields["price"] = .record(["alone": .bool(alone), "text": .string(alone ? String(paidStars) : paidStars.prettyNumber),
                                       "star": .string(StoryStreamImages.starName(alone ? .white : .white.withAlphaComponent(0.6)))])
        }
        if isAdmin {
            fields["live"] = icon("live", StoryStreamImages.liveName, storyStreamLiveBadgeSize)
        }
        if let position {
            fields["crown"] = icon("crown", StoryStreamImages.crownName, storyStreamCrownSize)
            fields["rank"] = .string(String(position))
        }
        return StoryStreamRow(id: rowId, message: message, position: position, copyText: value, fields: fields, stickerNames: stickerNames)
    }

    func pinned(_ message: GroupCallMessagesContext.Message, id: String, now: Int32) -> Value? {
        guard let amount = message.paidStars else { return nil }
        let color = getStarAmountColorMapping(value: amount)
        let title = peerName(message)
        return .record([
            "id": .string(id), "title": .string(title.prefixWithDots(30)),
            "date": .int(Int(message.date)), "lifetime": .int(Int(message.lifetime)), "now": .int(Int(now)),
            "scale": .double(System.backingScale), "live": .bool(message.id.space == .remote), "t0": .double(LoomHostClock.now),
            "color": .string(StoryStreamHex.rgba(color, alpha: 1)), "tint": .string(StoryStreamHex.rgba(color, alpha: 0.2)),
            "members": .string(StoryStreamHex.rgba(GroupCallTheme.membersColor, alpha: 0.5)),
            "av": avatar(message), "label": .string(title), "value": stars(amount)
        ])
    }

    func release(_ row: StoryStreamRow) {
        registry.unregister(row.id)
        images.removeStickers(row.stickerNames)
    }
}
