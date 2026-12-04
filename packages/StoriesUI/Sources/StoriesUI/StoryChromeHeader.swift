import AppKit
import AvatarUI
import DateUtils
import Localization
import LoomCore
import Postbox
import ShortPeerRow
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

struct StoryChromeHeaderContent: Equatable {
    struct Repost: Equatable {
        let avatar: String?
    }

    struct Author: Equatable {
        let avatar: String
        let name: NSAttributedString
    }

    enum Privacy: Equatable {
        case closeFriends
        case selectedContacts
        case contacts

        var image: String {
            switch self {
            case .closeFriends: return StoryChromeImages.privacyCloseFriends
            case .selectedContacts: return StoryChromeImages.privacySelectedContacts
            case .contacts: return StoryChromeImages.privacyContacts
            }
        }

        var value: String {
            switch self {
            case .closeFriends: return L.storyPrivacy.closeFriends
            case .selectedContacts: return L.storyPrivacy.selectUsers
            case .contacts: return L.storyPrivacy.contacts
            }
        }
    }

    var avatar: String
    var title: NSAttributedString
    var date: NSAttributedString
    var accessibilityTitle: String
    var isBot: Bool
    var isLive: Bool
    var ringColor: String
    var repost: Repost?
    var author: Author?
    var dateTargetPeerId: PeerId?
    var dateLabel: String
    var hasMore: Bool
    var hasMuted: Bool
    var privacy: Privacy?
}

extension StoryChromeHeaderContent {
    init?(context: any AccountContextProtocol, arguments: StoryArguments, groupId: PeerId, peer: Peer?, story: StoryContentItem, slice: StoryContentContextState.FocusedSlice, images: StoryChromeImages) {
        guard let peer = peer else {
            return nil
        }
        let item = story.storyItem
        let presentation = arguments.interaction.presentation
        let itemPeer = story.itemPeer?._asPeer() ?? peer
        images.avatars.update([itemPeer])

        let date = NSMutableAttributedString()
        let color = NSColor.white.withAlphaComponent(0.8)

        var repost: Repost?
        var dateTargetPeerId: PeerId?
        var dateLabel = ""
        if let mediaCall = presentation.mediaCall {
            let subtitle: String
            if let members = mediaCall.members {
                subtitle = L.story.controlsLiveStreamWatching(max(1, members.totalCount))
            } else {
                subtitle = L.story.controlsLiveStreamLoading
            }
            date.append(string: subtitle, color: NSColor.white, font: .medium(.small))
        } else if let forwardInfo = item.forwardInfo {
            switch forwardInfo {
            case let .known(forwardPeer, _, _):
                date.append(string: forwardPeer._asPeer().compactDisplayTitle, color: NSColor.white, font: .medium(.small))
                date.append(string: " \(L.unscoped.bullet) ", color: color, font: .medium(.small))
                dateTargetPeerId = forwardPeer.id
                dateLabel = forwardPeer._asPeer().compactDisplayTitle
                images.avatars.update([forwardPeer._asPeer()])
                repost = Repost(avatar: LoomPeerAvatars.name(forwardPeer.id))
            case let .unknown(name, _):
                date.append(string: name, color: NSColor.white, font: .medium(.small))
                date.append(string: " \(L.unscoped.bullet) ", color: color, font: .medium(.small))
                repost = Repost(avatar: nil)
            }
        }

        var author: Author?
        if let value = item.author {
            date.append(string: "\(L.unscoped.bullet) ", color: color, font: .medium(.small))
            images.avatars.update([value._asPeer()])
            let name = NSAttributedString(string: value._asPeer().compactDisplayTitle, attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.8), .font: NSFont.medium(.small)])
            author = Author(avatar: LoomPeerAvatars.name(value.id), name: name)
            dateTargetPeerId = value.id
            dateLabel = value._asPeer().compactDisplayTitle
        }

        if presentation.mediaCall == nil {
            if item.expirationTimestamp < context.timestamp {
                date.append(string: stringForFullDate(timestamp: item.timestamp), color: color, font: .medium(.small))
            } else {
                date.append(string: DateUtils.string(forRelativeLastSeen: item.timestamp), color: color, font: .medium(.small))
            }
        }

        if item.isEdited {
            date.append(string: " \(L.unscoped.bullet) ", color: color, font: .medium(.small))
            date.append(string: L.story.controlsEdited, color: color, font: .medium(.short))
        }

        let title = NSMutableAttributedString()
        if let value = story.itemPeer {
            title.append(string: value._asPeer().displayTitle, color: .white, font: .medium(.title))
        } else {
            title.append(string: context.peerId == groupId ? L.story.controlsYourStory : peer.displayTitle, color: .white, font: .medium(.title))
        }
        if story.dayCounters != nil, let position = story.position {
            title.append(string: " \(L.unscoped.bullet) \(position + 1)/\(slice.totalCount)", color: color, font: .normal(.small))
        }

        let ringColor: String
        if item.isLiveStream {
            let value = theme.colors.parent.isMonochrome ? NSColor.white : AvatarStoryIndicatorComponent.ActiveColors.default.stream[0]
            ringColor = StoryChromeColor.hex(value)
        } else {
            ringColor = ""
        }

        let privacy: Privacy?
        if item.isCloseFriends {
            privacy = .closeFriends
        } else if item.isSelectedContacts {
            privacy = .selectedContacts
        } else if item.isContacts {
            privacy = .contacts
        } else {
            privacy = nil
        }

        self.init(
            avatar: LoomPeerAvatars.name(itemPeer.id),
            title: title,
            date: date,
            accessibilityTitle: title.string,
            isBot: peer.isBot,
            isLive: item.isLiveStream,
            ringColor: ringColor,
            repost: repost,
            author: author,
            dateTargetPeerId: dateTargetPeerId,
            dateLabel: dateLabel,
            hasMore: !(context.peerId == groupId || peer.isBot),
            hasMuted: arguments.interaction.canBeMuted(item),
            privacy: privacy
        )
    }
}

enum StoryChromeColor {
    static func hex(_ color: NSColor) -> String {
        let value = color.usingColorSpace(.sRGB) ?? color
        let red = Int((value.redComponent * 255).rounded())
        let green = Int((value.greenComponent * 255).rounded())
        let blue = Int((value.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}

struct StoryChromeHeaderSizes: Equatable {
    var title: CGSize = .zero
    var date: CGSize = .zero
    var authorName: CGSize = .zero
    var repostIcon: CGSize = .zero
    var live: CGSize = .zero
}

struct StoryChromeHeaderLayout: Equatable {
    static let avatar: CGFloat = 32
    static let containerY: CGFloat = 4
    static let containerHeight: CGFloat = 56
    static let button: CGFloat = 24
    static let inline: CGFloat = 16
    static let inlineAvatar: CGFloat = 12
    static let repostWithAvatar: CGFloat = 27
    static let repostPlain: CGFloat = 12
    static let authorNameMaxWidth: CGFloat = 100

    var author: CGRect = .zero
    var title: CGPoint = .zero
    var dateContainer: CGRect = .zero
    var date: CGPoint = .zero
    var repost: CGRect = .zero
    var repostIcon: CGPoint = .zero
    var repostAvatar: CGPoint = .zero
    var live: CGRect = .zero
    var authorView: CGRect = .zero
    var authorAvatar: CGPoint = .zero
    var authorName: CGPoint = .zero
    var more: CGRect = .zero
    var privacy: CGRect = .zero
    var muted: CGRect = .zero

    static func centered(_ container: CGFloat, _ value: CGFloat) -> CGFloat {
        ((container - value) / 2).rounded()
    }

    static func repostWidth(_ repost: StoryChromeHeaderContent.Repost?) -> CGFloat {
        guard let repost else { return 0 }
        return repost.avatar != nil ? repostWithAvatar : repostPlain
    }

    static func authorWidth(_ author: StoryChromeHeaderContent.Author?, nameWidth: CGFloat) -> CGFloat {
        guard author != nil else { return 0 }
        return inlineAvatar + 3 + nameWidth
    }

    static func textWidth(width: CGFloat, content: StoryChromeHeaderContent, authorNameWidth: CGFloat) -> CGFloat {
        var value = width - 24 - avatar - 20
        if content.hasMuted { value -= 20 }
        if content.hasMore { value -= 20 }
        if content.privacy != nil { value -= 20 }
        if content.repost != nil { value -= repostWidth(content.repost) + 3 }
        if content.author != nil { value -= authorWidth(content.author, nameWidth: authorNameWidth) + 3 }
        return value
    }

    static func make(width: CGFloat, content: StoryChromeHeaderContent, sizes: StoryChromeHeaderSizes) -> StoryChromeHeaderLayout {
        var layout = StoryChromeHeaderLayout()
        let authorY = containerY + centered(containerHeight, avatar)
        layout.author = CGRect(x: 12, y: authorY, width: sizes.title.width + sizes.date.width + avatar + 10, height: avatar)
        let textX = avatar + 10
        layout.title = CGPoint(x: textX, y: content.isBot ? centered(avatar, sizes.title.height) : 0)

        let dateHeight = sizes.date.height
        var containerWidth = sizes.date.width
        var firstMaxX: CGFloat?

        if content.repost != nil {
            let repostW = repostWidth(content.repost)
            containerWidth += repostW + 3
            layout.repost = CGRect(x: 0, y: centered(dateHeight, inline), width: repostW, height: inline)
            layout.repostIcon = CGPoint(x: 0, y: centered(inline, sizes.repostIcon.height))
            layout.repostAvatar = CGPoint(x: sizes.repostIcon.width + 3, y: centered(inline, inlineAvatar))
        }
        if content.isLive {
            containerWidth += sizes.live.width + 3
            layout.live = CGRect(x: 0, y: centered(dateHeight, sizes.live.height) + 1, width: sizes.live.width, height: sizes.live.height)
        }
        if content.author != nil {
            let authorW = authorWidth(content.author, nameWidth: sizes.authorName.width)
            containerWidth += authorW + 3
            layout.authorView = CGRect(x: 0, y: centered(dateHeight, inline), width: authorW, height: inline)
            layout.authorAvatar = CGPoint(x: 0, y: centered(inline, inlineAvatar))
            layout.authorName = CGPoint(x: inlineAvatar + 3, y: centered(inline, sizes.authorName.height))
        }
        if content.isLive {
            firstMaxX = layout.live.maxX
        } else if content.repost != nil {
            firstMaxX = layout.repost.maxX
        } else if content.author != nil {
            firstMaxX = layout.authorView.maxX
        }
        layout.date = CGPoint(x: firstMaxX.map { $0 + 3 } ?? 0, y: centered(dateHeight, dateHeight))
        layout.dateContainer = CGRect(x: textX, y: avatar - dateHeight, width: containerWidth, height: dateHeight)

        let buttonY = containerY + centered(containerHeight, button)
        var controlX = width
        if content.hasMore {
            controlX -= button + 5
            layout.more = CGRect(x: controlX, y: buttonY, width: button, height: button)
        }
        if content.privacy != nil {
            controlX -= button + 5
            layout.privacy = CGRect(x: controlX, y: buttonY, width: button, height: button)
        }
        if content.hasMuted {
            controlX -= button + 5
            layout.muted = CGRect(x: controlX, y: buttonY, width: button, height: button)
        }
        return layout
    }
}

enum StoryChromeHeaderRecord {
    static func rect(_ value: CGRect, _ extra: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "x": .double(Double(value.minX)),
            "y": .double(Double(value.minY)),
            "w": .double(Double(value.width)),
            "h": .double(Double(value.height)),
        ]
        for (key, item) in extra {
            fields[key] = item
        }
        return .record(fields)
    }

    static func make(content: StoryChromeHeaderContent, layout: StoryChromeHeaderLayout, animated: Bool, titleSpans: Value, dateSpans: Value, nameSpans: Value) -> Value {
        var head: [String: Value] = [
            "visible": .bool(true),
            "animated": .bool(animated),
            "avatar": .string(content.avatar),
            "ring": .string(content.ringColor),
        ]

        var author: [String: Value] = [:]
        author["label"] = .string(content.accessibilityTitle)
        author["value"] = .string(content.isBot ? "" : content.date.string)
        author["dateLabel"] = .string(content.dateLabel)
        head["author"] = rect(layout.author, author)

        head["title"] = .record([
            "x": .double(Double(layout.title.x)),
            "y": .double(Double(layout.title.y)),
            "spans": titleSpans,
        ])

        var date: [String: Value] = [:]
        date["on"] = .bool(!content.isBot)
        date["press"] = .bool(content.dateTargetPeerId != nil)
        date["swallow"] = .bool(content.dateTargetPeerId == nil && content.repost != nil)
        date["tx"] = .double(Double(layout.date.x))
        date["ty"] = .double(Double(layout.date.y))
        date["spans"] = dateSpans
        head["date"] = rect(layout.dateContainer, date)

        var live: [String: Value] = [:]
        live["on"] = .bool(content.isLive)
        head["live"] = rect(layout.live, live)

        var repost: [String: Value] = [:]
        repost["on"] = .bool(content.repost != nil)
        repost["iconX"] = .double(Double(layout.repostIcon.x))
        repost["iconY"] = .double(Double(layout.repostIcon.y))
        let repostIcon: CGSize = content.repost != nil ? StoryChromeImages.repostSize : .zero
        repost["iconW"] = .double(Double(repostIcon.width))
        repost["iconH"] = .double(Double(repostIcon.height))
        repost["avatar"] = .string(content.repost?.avatar ?? "")
        repost["avatarX"] = .double(Double(layout.repostAvatar.x))
        repost["avatarY"] = .double(Double(layout.repostAvatar.y))
        head["repost"] = rect(layout.repost, repost)

        var byline: [String: Value] = [:]
        byline["on"] = .bool(content.author != nil)
        byline["avatar"] = .string(content.author?.avatar ?? "")
        byline["avatarX"] = .double(Double(layout.authorAvatar.x))
        byline["avatarY"] = .double(Double(layout.authorAvatar.y))
        byline["nameX"] = .double(Double(layout.authorName.x))
        byline["nameY"] = .double(Double(layout.authorName.y))
        byline["spans"] = nameSpans
        head["byline"] = rect(layout.authorView, byline)

        var more: [String: Value] = [:]
        more["on"] = .bool(content.hasMore)
        more["label"] = .string(L.voiceOver.commonMore)
        head["more"] = rect(layout.more, more)

        var privacy: [String: Value] = [:]
        privacy["on"] = .bool(content.privacy != nil)
        privacy["image"] = .string(content.privacy?.image ?? "")
        privacy["label"] = .string(L.storyPrivacy.titlePrivacy)
        privacy["value"] = .string(content.privacy?.value ?? "")
        head["privacy"] = rect(layout.privacy, privacy)

        var muted: [String: Value] = [:]
        muted["on"] = .bool(content.hasMuted)
        head["muted"] = rect(layout.muted, muted)

        return .record(head)
    }
}
