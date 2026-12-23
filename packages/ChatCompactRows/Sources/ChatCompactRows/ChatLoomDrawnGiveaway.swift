import Colors
import InlineStickerLayer
import LoomUI
import ChatDrawnRows
import Foundation; import InputTextView
import LoomCore
import Postbox

extension ChatLoomDrawnGiveaway {
    static let giftCornerRadius: CGFloat = 10
    private static let badges = ChatLoomDrawnCache<String, BadgeArtwork>(limit: 64)

    static func giftContainer(rowWidth: CGFloat, rowHeight: CGFloat, contentSize: NSSize) -> CGRect {
        let size = NSMakeSize(contentSize.width + 20, contentSize.height)
        return CGRect(x: CGFloat(round((rowWidth - size.width) / 2.0)), y: CGFloat(round((rowHeight - size.height) / 2.0)), width: size.width, height: size.height)
    }

    final class BadgeArtwork {
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
        let label: TelegramTextLayout
        let fill: PlatformColor
        let around: PlatformColor?

        init(text: String, fill: PlatformColor, under: PlatformColor, around: PlatformColor?, size: CGSize, scale: CGFloat) {
            width = (size.width * scale).rounded()
            height = (size.height * scale).rounded()
            self.scale = scale
            self.fill = fill
            self.around = around
            label = TelegramTextLayout(LoomCoreTextBackend.Label(text, font: .avatar(.small), color: under.cgColor), lineLimit: 1, truncation: .middle)
        }

        func place(at origin: CGPoint, in chrome: inout ChatLoomDrawnChrome) -> Bool {
            let frame = CGRect(origin: origin, size: CGSize(width: width / scale, height: height / scale))
            var inner = frame
            if let around {
                var rim = ChatLoomDrawnElement.rect("gwBadgeRim", frame, color: around, radius: frame.height / 2)
                rim.continuous = false
                guard chrome.element(rim) else { return false }
                inner = frame.insetBy(dx: 2, dy: 2)
            }
            var pill = ChatLoomDrawnElement.rect("gwBadge", inner, color: fill, radius: inner.height / 2)
            pill.continuous = false
            let point = frame.focus(label.layoutSize).offsetBy(dx: origin.x, dy: origin.y).origin
            return chrome.element(pill) && chrome.add("gwBadgeLabel", label, at: point) != nil
        }
    }

    static func badgeImage(text: String, fill: PlatformColor, under: PlatformColor, around: PlatformColor?, size: NSSize, scale: CGFloat) -> BadgeArtwork? {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite, scale.isFinite, scale > 0 else { return nil }
        let key = "\(text)|\(fill.argb)|\(under.argb)|\(around?.argb ?? 0)|\(around == nil)|\(size.width)x\(size.height)|\(scale)"
        let artwork: BadgeArtwork = badges.value(key) {
            BadgeArtwork(text: text, fill: fill, under: under, around: around, size: size, scale: scale)
        }
        return artwork
    }

    public struct Channel {
        let peer: Peer
        let text: ChatDrawnSelectableText
        let plan: LoomRecord
        let color: PlatformColor
    }

    public struct Prizes {
        let description: ChatDrawnSelectableText
        let with: ChatDrawnSelectableText
    }

    public struct Badge {
        let text: String
        let size: NSSize
        let fill: PlatformColor
        let under: PlatformColor
        let around: PlatformColor?
    }

    public static func draw(_ card: ChatCompactGiveawayCard, origin: CGPoint, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        func frame(_ key: String) -> CGRect { card.plan.frame(key).offsetBy(dx: origin.x, dy: origin.y) }
        guard chrome.element(.media("gwSticker", kind: "gw", argument: card.source.sticker.rawValue, frame("sticker"))) else { return nil }
        let badge = card.source.badge
        guard let artwork = badgeImage(text: badge.text, fill: badge.fill, under: badge.under, around: badge.around, size: badge.size, scale: card.source.scale),
              artwork.place(at: frame("badge").origin, in: &chrome),
              let body = chrome.body(card.header, at: frame("header").origin) else { return nil }
        if let prizes = card.prizes {
            guard chrome.add("gwpd", prizes.description, at: frame("description").origin) != nil,
                  chrome.add("gwpw", prizes.with, at: frame("separator").origin) != nil else { return nil }
            for (index, line) in [frame("left"), frame("right")].enumerated() where line.width != 0 {
                guard chrome.element(.rect("gwpl\(index)", line.standardized, color: card.source.grayColor.withAlphaComponent(0.5))) else { return nil }
            }
        }
        guard chrome.add("gwpi", card.prizesInfo, at: frame("prize").origin) != nil else { return nil }
        if let text = card.participants, chrome.add("gwpa", text, at: frame("participants").origin) == nil { return nil }
        for (index, channel) in card.channels.enumerated() {
            func part(_ key: String) -> CGRect { channel.plan.frame(key).offsetBy(dx: origin.x, dy: origin.y) }
            let chip = part("chip")
            guard ChatLoomDrawnChrome.valid(chip),
                  chrome.element(.rect("gwChip\(index)", chip, color: channel.color.withAlphaComponent(0.2), radius: chip.height / 2)) else { return nil }
            let photo = channel.peer.smallProfileImage?.resource.id.stringRepresentation ?? ""
            let avatar = ChatLoomDrawnRichImages.avatar(channel.peer, token: "gw_\(channel.peer.id.toInt64())_\(photo)", font: .avatar(7))
            guard chrome.element(.source("gwChipAvatar\(index)", avatar, part("avatar"), mode: "stretch")),
                  chrome.add("gwc\(index)", channel.text, at: part("label").origin) != nil else { return nil }
            chrome.anchor("giveaway:peer:\(channel.peer.id.toInt64())", chip)
        }
        if let country = card.country, chrome.add("gwco", country, at: frame("country").origin) == nil { return nil }
        guard chrome.add("gwwi", card.winner, at: frame("winner").origin) != nil else { return nil }
        if let activity = card.source.activity, let title = card.action {
            let button = frame("action")
            guard chrome.element(.rect("gwAction", button, color: activity.withAlphaComponent(0.1), radius: .cornerRadius)),
                  chrome.add("gwat", title, at: frame("title").origin) != nil else { return nil }
            chrome.anchor("giveaway:action", button)
        }
        return chrome.bubble(body: body)
    }
}
