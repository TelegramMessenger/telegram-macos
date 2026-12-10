import Cocoa
import CoreGraphics
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import LoomCore
import LoomUI
import ShortPeerRow
import Strings
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import ColorPalette

extension StoryInputKind {
    var documentKind: String {
        switch self {
        case .liveStream: return "live"
        case .bot: return "bot"
        case .channel: return "channel"
        case .reply: return "reply"
        case .unavailable: return "unavailable"
        case .premiumRequired: return "premium"
        case .mine: return "mine"
        }
    }

    var reservesStageInset: CGFloat {
        self == .bot ? 50 : 110
    }
}

enum StoryInputIcon: String, CaseIterable {
    case more
    case delete
    case likeCount
    case viewers
    case share
    case repost
    case like
    case likePressed
    case emoji
    case emojiPressed
    case stickers
    case stickersPressed
    case attach
    case attachPressed
    case voice
    case voicePressed
    case videoMessage
    case videoMessagePressed
    case send
    case sendPressed
    case sharePressed
    case setPrice
    case setPricePressed
    case toggleConceal
    case toggleReveal
    case toggleRevealUnread

    var name: String {
        switch self {
        case .send, .sendPressed:
            return StoryInputLoomLibrary.iconPrefix + rawValue + "." + darkAppearance.colors.accent.storyInputHex + (System.liquidGlass ? ".glass" : ".plain")
        default:
            return StoryInputLoomLibrary.iconPrefix + rawValue
        }
    }

    static let reactionIcons: [StoryInputIcon] = [.like, .likePressed, .emoji, .emojiPressed, .stickers, .stickersPressed]

    static func icons(for kind: StoryInputKind) -> [StoryInputIcon] {
        switch kind {
        case .mine:
            return [.more, .delete, .likeCount]
        case .channel:
            return [.viewers, .share, .repost] + reactionIcons
        case .reply:
            return [.attach, .attachPressed] + reactionIcons + [.voice, .voicePressed, .videoMessage, .videoMessagePressed, .send, .sendPressed, .share, .sharePressed]
        case .liveStream:
            return [.toggleConceal, .toggleReveal, .toggleRevealUnread, .emoji, .emojiPressed, .setPrice, .setPricePressed, .voice, .voicePressed, .send, .sendPressed]
        default:
            return []
        }
    }

    var image: CGImage {
        switch self {
        case .viewers:
            return TelegramThemeHooks.shared.image(.iconStoryViewers).precomposed(NSColor.white)
        case .share:
            return TelegramThemeHooks.shared.image(.iconStoryShare).precomposed(NSColor.white)
        case .repost:
            return TelegramThemeHooks.shared.image(.iconStoryInputRepost).precomposed(NSColor.white)
        case .like:
            return TelegramThemeHooks.shared.image(.iconStoryLike).precomposed(NSColor(0xffffff, 1))
        case .likePressed:
            return TelegramThemeHooks.shared.image(.iconStoryLike).precomposed(NSColor(0xffffff, 0.8))
        case .emoji:
            return TelegramThemeHooks.shared.image(.iconEntertainments).precomposed(NSColor(0xffffff, 1))
        case .emojiPressed:
            return TelegramThemeHooks.shared.image(.iconEntertainments).precomposed(NSColor(0xffffff, 0.8))
        case .stickers:
            return TelegramThemeHooks.shared.image(.iconChatEntertainmentSticker).precomposed(NSColor(0xffffff, 1))
        case .stickersPressed:
            return TelegramThemeHooks.shared.image(.iconChatEntertainmentSticker).precomposed(NSColor(0xffffff, 0.8))
        case .more:
            return TelegramThemeHooks.shared.image(.iconStoryMore).precomposed(NSColor.white)
        case .delete:
            return TelegramThemeHooks.shared.image(.iconStoryDelete).precomposed(NSColor.white)
        case .likeCount:
            return TelegramThemeHooks.shared.image(.iconStoryLikeCount).precomposed()
        case .attach:
            return TelegramThemeHooks.shared.image(.iconChatAttach).precomposed(NSColor(0xffffff, 1))
        case .attachPressed:
            return TelegramThemeHooks.shared.image(.iconChatAttach).precomposed(NSColor(0xffffff, 0.8))
        case .voice:
            return TelegramThemeHooks.shared.image(.iconRecordVoice).precomposed(NSColor(0xffffff, 1))
        case .voicePressed:
            return TelegramThemeHooks.shared.image(.iconRecordVoice).precomposed(NSColor(0xffffff, 0.8))
        case .videoMessage:
            return TelegramThemeHooks.shared.image(.iconRecordVideoMessage).precomposed(NSColor(0xffffff, 1))
        case .videoMessagePressed:
            return TelegramThemeHooks.shared.image(.iconRecordVideoMessage).precomposed(NSColor(0xffffff, 0.8))
        case .send:
            if System.liquidGlass {
                return TelegramThemeHooks.shared.image(.iconSendMessageSmall).precomposed(darkAppearance.colors.underSelectedColor)
            }
            return TelegramThemeHooks.shared.image(.iconSendMessage).precomposed(darkAppearance.colors.accent)
        case .sendPressed:
            if System.liquidGlass {
                return TelegramThemeHooks.shared.image(.iconSendMessageSmall).precomposed(darkAppearance.colors.underSelectedColor)
            }
            return TelegramThemeHooks.shared.image(.iconSendMessage).precomposed(darkAppearance.colors.accent.darker())
        case .sharePressed:
            return TelegramThemeHooks.shared.image(.iconStoryShare).precomposed(NSColor(0xffffff, 0.8))
        case .setPrice:
            return TelegramThemeHooks.shared.image(.iconInputSuggestPost).precomposed(NSColor(0xffffff, 1))
        case .setPricePressed:
            return TelegramThemeHooks.shared.image(.iconInputSuggestPost).precomposed(NSColor(0xffffff, 0.8))
        case .toggleConceal:
            return StoryInputIcon.toggleGlyph(.iconLiveStreamMessageConceal, unread: false)
        case .toggleReveal:
            return StoryInputIcon.toggleGlyph(.iconLiveStreamMessageReveal, unread: false)
        case .toggleRevealUnread:
            return StoryInputIcon.toggleGlyph(.iconLiveStreamMessageReveal, unread: true)
        }
    }

    private static func toggleGlyph(_ icon: TelegramThemeImage, unread: Bool) -> CGImage {
        return generateImage(NSMakeSize(24, 24), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            let image = TelegramThemeHooks.shared.image(icon).precomposed(.white)
            let imageRect = size.bounds.focus(image.backingSize)
            ctx.draw(image, in: imageRect)
            guard unread else {
                return
            }
            let rect = NSMakeRect(image.backingSize.width - 6, image.backingSize.height / 2 - 8, 6, 6)
            ctx.saveGState()
            let ellipseRect = rect.insetBy(dx: -1, dy: -1)
            ctx.addEllipse(in: ellipseRect)
            ctx.clip()
            ctx.clear(ellipseRect)
            ctx.restoreGState()
            ctx.setFillColor(darkPalette.accent.cgColor)
            ctx.fillEllipse(in: rect)
        })!
    }
}

struct StoryInputMineModel: Equatable {
    var hasStory = false
    var seenCount: Int?
    var reactedCount: Int?
    var avatars: String = ""
    var avatarsWidth: CGFloat = 0
}

struct StoryInputChannelModel: Equatable {
    var hasStory = false
    var seenCount: Int?
    var reactedCount: Int?
    var forwardCount: Int?
    var sharable: Bool = false
    var hasOwnReaction: Bool = false
    var hasReaction: Bool = false
    var wideInput = false
    var emojiState = 0

    static func make(story: StoryContentItem, previous: StoryInputChannelModel = StoryInputChannelModel()) -> StoryInputChannelModel {
        var model = previous
        let views = story.storyItem.views
        model.hasStory = true
        model.seenCount = views?.seenCount
        model.reactedCount = views?.reactedCount
        model.forwardCount = views?.forwardCount
        model.sharable = story.sharable
        model.hasOwnReaction = story.storyItem.myReaction != nil
        return model
    }
}

struct StoryInputModel: Equatable {
    var kind: StoryInputKind
    var noticeSize: CGSize = .zero
    var mine = StoryInputMineModel()
    var channel = StoryInputChannelModel()
    var reply: Value = .null
    var live: Value = .null
    var isReady = true
    var icons: [StoryInputIcon: CGSize] = [:]

    private func iconValue(_ icon: StoryInputIcon) -> Value {
        let size = icons[icon] ?? .zero
        return .record([
            "name": .string(icon.name),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ])
    }

    var value: Value {
        let isChannel = kind == .channel
        let decimalSeparator = isChannel ? (Locale.current.decimalSeparator ?? ".") : "."
        let reactionIcons: Value
        if isChannel || kind == .reply {
            var reactionDict: [String: Value] = [:]
            for icon in StoryInputIcon.reactionIcons {
                reactionDict[icon.rawValue] = iconValue(icon)
            }
            reactionIcons = .record(reactionDict)
        } else {
            reactionIcons = .null
        }
        let noticeRecord: Value = .record([
            "w": .double(Double(noticeSize.width)),
            "h": .double(Double(noticeSize.height)),
        ])
        let mineSeenCount: Value = mine.seenCount.map(Value.int) ?? .null
        let mineReactedCount: Value = mine.reactedCount.map(Value.int) ?? .null
        let mineRecord: Value = .record([
            "hasStory": .bool(mine.hasStory),
            "seenCount": mineSeenCount,
            "reactedCount": mineReactedCount,
            "avatars": .string(mine.avatars),
            "avatarsW": .double(Double(mine.avatarsWidth)),
            "more": iconValue(.more),
            "delete": iconValue(.delete),
            "likeIcon": iconValue(.likeCount),
        ])
        let channelSeenCount: Value = channel.seenCount.map(Value.int) ?? .null
        let channelReactedCount: Value = channel.reactedCount.map(Value.int) ?? .null
        let channelForwardCount: Value = channel.forwardCount.map(Value.int) ?? .null
        let channelRecord: Value = .record([
            "hasStory": .bool(channel.hasStory),
            "seenCount": channelSeenCount,
            "reactedCount": channelReactedCount,
            "forwardCount": channelForwardCount,
            "decimalSeparator": .string(decimalSeparator),
            "sharable": .bool(channel.sharable),
            "hasOwnReaction": .bool(channel.hasOwnReaction),
            "hasReaction": .bool(channel.hasReaction),
            "wideInput": .bool(channel.wideInput),
            "emojiState": .int(channel.emojiState),
            "viewsIcon": iconValue(.viewers),
            "share": iconValue(.share),
            "repost": iconValue(.repost),
        ])
        let root: [String: Value] = [
            "kind": .string(kind.documentKind),
            "ready": .bool(isReady),
            "reactionIcons": reactionIcons,
            "reply": reply,
            "live": live,
            "notice": noticeRecord,
            "mine": mineRecord,
            "channel": channelRecord,
        ]
        return .record(root)
    }
}

final class StoryInputImageStore {
    private let lock = NSLock()
    private var images: [String: CGImage] = [:]
    private var sizes: [String: CGSize] = [:]

    func set(_ image: CGImage, name: String) {
        lock.lock()
        images[name] = image
        lock.unlock()
    }

    func remove(name: String) {
        lock.lock()
        images[name] = nil
        lock.unlock()
    }

    func image(_ name: String) -> CGImage? {
        lock.lock()
        let stored = images[name]
        lock.unlock()
        if let stored {
            return stored
        }
        guard name.hasPrefix(StoryInputLoomLibrary.iconPrefix), let icon = StoryInputIcon.allCases.first(where: { $0.name == name }) else {
            return nil
        }
        let image = icon.image
        lock.lock()
        images[name] = image
        sizes[name] = image.backingSize
        lock.unlock()
        return image
    }

    func install(_ icon: StoryInputIcon) -> CGSize {
        let name = icon.name
        lock.lock()
        defer { lock.unlock() }
        if let size = sizes[name] {
            return size
        }
        let image = icon.image
        let size = image.backingSize
        images[name] = image
        sizes[name] = size
        return size
    }
}

enum StoryInputSeenAvatars {
    static let diameter: CGFloat = 24

    static func width(count: Int) -> CGFloat {
        let count = CGFloat(count)
        var width = diameter + count * (diameter / 2)
        if count == 1 {
            width -= diameter / 2
        }
        return width - (count - 1)
    }

    static func compose(_ images: [CGImage]) -> CGImage? {
        guard !images.isEmpty else {
            return nil
        }
        let size = NSMakeSize(width(count: images.count), diameter)
        let spacing = diameter - 10
        return generateImage(size, scale: System.backingScale, rotatedContext: { size, context in
            context.clear(size.bounds)
            var currentX = diameter + spacing * CGFloat(images.count - 1) - diameter
            for image in images {
                context.saveGState()
                context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
                context.scaleBy(x: 1.0, y: -1.0)
                context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
                let imageRect = CGRect(origin: CGPoint(x: currentX, y: 0.0), size: CGSize(width: diameter, height: diameter))
                context.setBlendMode(.clear)
                context.setFillColor(NSColor.red.cgColor)
                context.fillEllipse(in: imageRect.insetBy(dx: -1.0, dy: -1.0))
                context.setBlendMode(.normal)
                context.draw(image, in: imageRect)
                currentX -= spacing
                context.restoreGState()
            }
        })
    }

    static func signal(context: any AccountContextProtocol, peers: [Peer]) -> Signal<CGImage?, NoError> {
        let signals: [Signal<(CGImage?, Bool), NoError>] = peers.map { peer in
            peerAvatarImage(account: context.account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(diameter * System.backingScale, diameter * System.backingScale), font: .avatar(14), genCap: true, synchronousLoad: false)
        }
        return combineLatest(signals) |> map { values in
            compose(values.compactMap { $0.0 })
        }
    }
}

func storyInputSeenPeerItem(_ peer: Peer, context: any AccountContextProtocol, callback: @escaping (PeerId) -> Void) -> ContextMenuItem {
    let title = peer.displayTitle.prefixWithDots(20)
    return StoriesHooks.shared.makeSeenPeerMenuItem(title, peer, context, {
        callback(peer.id)
    })
}

enum StoryInputLoomLibrary {
    static let documentId = "stories.viewer.input"
    static let noticeMedia = "storyInput:notice"
    static let likeMedia = "storyInput:like"
    static let fieldMedia = "storyInput:field"
    static let sendAsMedia = "storyInput:sendAs"
    static let iconPrefix = "storyInput:icon:"
    static let imagePrefix = "storyInput:"
}
