import Foundation
import TelegramCallsCore
import Colors
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import Strings
import InputTextView
import ChatModeTypes
import ChatCore
import InputDataUI
import LoomCore
import LoomUI

private let storyStreamCrownSize: CGSize = TelegramThemeHooks.shared.image(.iconLiveStreamTopCrown).precomposed(PlatformColor.white.withAlphaComponent(0.7)).backingSize
private let storyStreamLiveBadgeSize: CGSize = generateLiveStreamBadge(fontSize: 7).backingSize

final class StoryStreamRow {
    let id: String
    let message: GroupCallMessagesContext.Message
    let position: Int32?
    let copyText: ChatTextSpans
    let value: Value
    fileprivate let hostIds: [String]
    fileprivate let stickerNames: [String]

    fileprivate init(id: String, message: GroupCallMessagesContext.Message, position: Int32?, copyText: ChatTextSpans, fields: [String: Value], hostIds: [String], stickerNames: [String]) {
        self.id = id
        self.message = message
        self.position = position
        self.copyText = copyText
        self.value = .record(LoomRecord(fields))
        self.hostIds = hostIds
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

        let (text, entities) = StoriesHooks.shared.fixUndefinedEmojies(message.text.isEmpty ? " " : message.text.fullTrimmed.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " "), message.entities)
        let value = ChatMessageEntities.caption(text, entities: entities, context: context, fontSize: 13,
                                                textColor: darkAppearance.colors.text, linkColor: darkAppearance.colors.accent, isDark: true)
        let content = LoomCaptionContent(value.captionSpans(playOnce: true))

        let title = peerName(message).prefixWithDots(20, mode: .middle)
        let name = StoryStreamCaption((position != nil ? "     " : "") + title, font: .medium(.text), color: darkAppearance.colors.text)
        let cutout = CGSize(width: name.size.width + 5, height: 20)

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

        var hostIds: [String] = []
        func caption(_ key: String, _ layout: LoomHostTextLayout?, icon: Value = .null) -> Value {
            guard let layout else { return .null }
            let id = rowId + ":" + key
            let generation = registry.register(id, layout.withFixedColors())
            hostIds.append(id)
            return .record(["id": .string(key), "s": LoomHostText.spans(id: id, generation: generation, text: layout.string as String),
                            "w": .double(layout.size.width), "h": .double(layout.size.height), "lines": .int(layout.lines.count), "icon": icon])
        }
        func icon(_ id: String, _ name: String, _ size: CGSize, origin: CGPoint = .zero) -> Value {
            .record(["id": .string(id), "n": .string(name), "x": .double(origin.x), "y": .double(origin.y),
                     "w": .double(size.width), "h": .double(size.height)])
        }
        var fields: [String: Value] = [
            "id": .string(rowId), "kind": "message", "blur": .bool(isAdmin), "spark": .bool(paidStars != nil),
            "bg": .string(paidStars.map { StoryStreamHex.rgba(getStarAmountColorMapping(value: $0), alpha: preview ? 1 : 0.6) } ?? ""),
            "av": avatar(message), "label": .string(peerName(message)), "message": .string(message.text),
            "name": caption("name", name.layout), "body": caption("body", body?.layout),
        ]
        if let paidStars {
            fields["stars"] = stars(paidStars)
            let key = message.text.isEmpty ? "amount" : "badge"
            if let label = StoryStreamStarsText(amount: paidStars, style: message.text.isEmpty ? .amount : .badge) {
                let star = icon(key + "Star", StoryStreamImages.starName(label.style.color), label.iconFrame.size, origin: label.iconFrame.origin)
                fields[key] = caption(key, label.layout, icon: star)
            }
        }
        if isAdmin {
            fields["live"] = icon("live", StoryStreamImages.liveName, storyStreamLiveBadgeSize)
            fields["admin"] = caption("admin", StoryStreamCaption(L.story.liveStreamMessageAdmin, font: .normal(.small), color: darkAppearance.colors.grayText).layout)
        }
        if let position {
            fields["crown"] = icon("crown", StoryStreamImages.crownName, storyStreamCrownSize)
            fields["rank"] = caption("position", StoryStreamCaption(String(position), font: .normal(10), color: .black).layout)
        }
        return StoryStreamRow(id: rowId, message: message, position: position, copyText: value, fields: fields, hostIds: hostIds, stickerNames: stickerNames)
    }

    func pinned(_ message: GroupCallMessagesContext.Message, id: String, now: Int32) -> Value? {
        guard let amount = message.paidStars else { return nil }
        let color = getStarAmountColorMapping(value: amount)
        let title = peerName(message)
        return .record([
            "id": .string(id), "title": .string(title.prefixWithDots(30)),
            "date": .int(Int(message.date)), "lifetime": .int(Int(message.lifetime)), "now": .int(Int(now)),
            "scale": .double(System.backingScale), "live": .bool(message.id.space == .remote), "t0": .double(ProcessInfo.processInfo.systemUptime),
            "color": .string(StoryStreamHex.rgba(color, alpha: 1)), "tint": .string(StoryStreamHex.rgba(color, alpha: 0.2)),
            "members": .string(StoryStreamHex.rgba(GroupCallTheme.membersColor, alpha: 0.5)),
            "av": avatar(message), "label": .string(title), "value": stars(amount)
        ])
    }

    func release(_ row: StoryStreamRow) {
        for id in row.hostIds {
            registry.unregister(id)
        }
        images.removeStickers(row.stickerNames)
    }
}
