import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import RevealOptions

extension EngineChatList.ForumTopicData {
    public var effectiveTitle: String {
        if let threadPeer {
            return threadPeer._asPeer().displayTitle
        } else {
            return self.title
        }
    }
}

enum ChatListTopicBlock {
    static let prefix = "chatlist-topic-block:"

    static func rects(for lines: [CGRect]) -> [CGRect] {
        var lines = lines
        if lines.count == 2, abs(lines[0].width - lines[1].width) < 40 {
            let width = max(lines[0].width, lines[1].width)
            lines[0].size.width = width
            lines[1].size.width = width
        }
        return lines.map { CGRect(x: 0, y: $0.minY - 3, width: $0.width + 10, height: $0.height + 5) }
    }

    static func name(rects: [CGRect], palette: String) -> String {
        prefix + palette + ":" + rects.map { "\(Int($0.minY)),\(Int($0.width)),\(Int($0.height))" }.joined(separator: ";")
    }

    static func image(named name: String, color: NSColor) -> CGImage? {
        guard name.hasPrefix(prefix),
              let rectFields = name.dropFirst(prefix.count).split(separator: ":", maxSplits: 1).last else { return nil }
        let fields = rectFields.split(separator: ";")
        guard (1...2).contains(fields.count) else { return nil }
        var rects: [CGRect] = []
        for field in fields {
            let values = field.split(separator: ",").compactMap { Int($0) }
            guard values.count == 3, (0...100).contains(values[0]),
                  (1...4096).contains(values[1]), (1...100).contains(values[2]) else { return nil }
            rects.append(CGRect(x: 0, y: values[0], width: values[1], height: values[2]))
        }
        return generateTextBlockImage(color: color, rects: rects, outerRadius: rects.count == 1 ? rects[0].height / 2 : 10,
                                      innerRadius: .cornerRadius)
    }
}

enum ChatListRevealKey: Int32 {
    case pin
    case unpin
    case mute
    case unmute
    case delete
    case archive
    case unarchive
    case read
    case unread
    case collapse
    case hide
    case unhide
    case closeTopic
    case reopenTopic

    static let actions: [String: Self] = [
        "pin": .pin, "unpin": .unpin, "mute": .mute, "unmute": .unmute, "delete": .delete,
        "archive": .archive, "unarchive": .unarchive, "read": .read, "unread": .unread,
        "collapse": .collapse, "hide": .hide, "unhide": .unhide, "closeTopic": .closeTopic, "reopenTopic": .reopenTopic
    ]

    var animation: RevealOptionAnimation {
        switch self {
        case .pin: return .init(name: "anim_pin")
        case .unpin: return .init(name: "anim_unpin", keysToColor: ["un Outlines.Group 1.Stroke 1"])
        case .mute: return .init(name: "anim_mute", keysToColor: ["un Outlines.Group 1.Stroke 1"])
        case .unmute: return .init(name: "anim_unmute")
        case .delete: return .init(name: "anim_delete")
        case .archive: return .init(name: "anim_archive", offset: 2, keysToColor: ["box2.box2.Fill 1"])
        case .unarchive: return .init(name: "anim_unarchive", scale: 0.52, offset: -6, keysToColor: ["box2.box2.Fill 1"])
        case .read: return .init(name: "anim_read")
        case .unread: return .init(name: "anim_unread", keysToColor: ["Oval.Oval.Stroke 1"])
        case .collapse, .hide: return .init(name: "anim_hide", scale: 1.1, offset: 2, keysToColor: ["Path 2.Path 2.Fill 1"])
        case .unhide: return .init(name: "anim_hide", offset: -15, keysToColor: ["Path 2.Path 2.Fill 1"], flip: true)
        case .closeTopic: return .init(name: "anim_pause")
        case .reopenTopic: return .init(name: "anim_play")
        }
    }

    var animationKey: Int32 {
        switch self {
        case .unpin:
            return ChatListRevealKey.pin.rawValue
        case .unmute:
            return ChatListRevealKey.mute.rawValue
        case .unarchive:
            return ChatListRevealKey.archive.rawValue
        case .unread:
            return ChatListRevealKey.read.rawValue
        case .unhide:
            return ChatListRevealKey.hide.rawValue
        case .reopenTopic:
            return ChatListRevealKey.closeTopic.rawValue
        default:
            return self.rawValue
        }
    }
}

func chatListGramBadgeIcon(highlighted: Bool, muted: Bool) -> CGImage {
    let color: NSColor
    if highlighted {
        color = theme.chatList.badgeSelectedBackgroundColor
    } else if muted {
        color = theme.chatList.badgeMutedBackgroundColor
    } else {
        color = theme.chatList.badgeBackgroundColor
    }
    let background = NSImage(named: "Icon_ChatList_GramBadgeBackground")!.precomposed(color)
    let foreground = NSImage(named: "Icon_ChatList_GramBadgeForeground")!.precomposed(highlighted ? theme.chatList.badgeSelectedTextColor : nil)
    return generateImage(background.backingSize, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.draw(background, in: size.bounds)
        ctx.draw(foreground, in: size.bounds)
    })!
}

func chatListAssistantBadgeIcon(highlighted: Bool, muted: Bool) -> CGImage {
    let color: NSColor
    let foreground: NSColor
    if highlighted {
        color = theme.chatList.badgeSelectedBackgroundColor
        foreground = theme.chatList.badgeSelectedTextColor
    } else if muted {
        color = theme.chatList.badgeMutedBackgroundColor
        foreground = theme.chatList.badgeMutedTextColor
    } else {
        color = theme.chatList.badgeBackgroundColor
        foreground = theme.chatList.badgeTextColor
    }
    let symbol: CGImage?
    if #available(macOS 11.0, *) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.precomposed(foreground)
    } else {
        symbol = nil
    }
    return generateImage(NSMakeSize(20, 20), contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: size.bounds)
        if let symbol {
            ctx.draw(symbol, in: size.bounds.focus(symbol.backingSize))
        }
    })!
}
