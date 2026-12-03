import Cocoa
import ChatModeTypes
import AvatarUI
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TGUIKit
import TelegramUtils
import Reactions

extension ChatLoomBubbleFamilies {
    public static let secret = ChatLoomBubbleFamilies(rawValue: 1 << 30)
    public static let sending = ChatLoomBubbleFamilies(rawValue: 1 << 31)
    public static let authorStatus = ChatLoomBubbleFamilies(rawValue: 1 << 32)
    public static let effects = ChatLoomBubbleFamilies(rawValue: 1 << 33)
    public static let avatars = ChatLoomBubbleFamilies(rawValue: 1 << 34)
    public static let share = ChatLoomBubbleFamilies(rawValue: 1 << 35)
    public static let psa = ChatLoomBubbleFamilies(rawValue: 1 << 36)
    public static let comments = ChatLoomBubbleFamilies(rawValue: 1 << 37)
    public static let via = ChatLoomBubbleFamilies(rawValue: 1 << 38)
    public static let listMode = ChatLoomBubbleFamilies(rawValue: 1 << 39)
    public static let badges = ChatLoomBubbleFamilies.authorStatus
    public static let topics = ChatLoomBubbleFamilies(rawValue: 1 << 50)
    public static let factCheck = ChatLoomBubbleFamilies(rawValue: 1 << 51)
    public static let sideAction = ChatLoomBubbleFamilies(rawValue: 1 << 52)
    public static let chrome: ChatLoomBubbleFamilies = [.secret, .sending, .authorStatus, .effects, .avatars, .share, .psa, .comments, .via, .listMode, .topics, .factCheck, .sideAction]

    static let chromeNames: [(String, ChatLoomBubbleFamilies)] = [
        ("secret", .secret), ("sending", .sending), ("authorStatus", .authorStatus), ("effects", .effects),
        ("avatars", .avatars), ("share", .share), ("psa", .psa), ("comments", .comments), ("via", .via), ("list", .listMode), ("topics", .topics), ("factCheck", .factCheck), ("sideAction", .sideAction), ("chrome", .chrome)
    ]
}

final class ChatLoomDrawnChromeAvatars: LoomImageSource {
    private var source: LoomPeerAvatars?
    private weak var account: Account?
    private var fallback: LoomImageSource?

    init(fallback: LoomImageSource? = nil) {
        self.fallback = fallback
    }

    func attach(fallback: LoomImageSource?) -> LoomImageSource {
        if fallback !== self { self.fallback = fallback }
        return self
    }

    static let messagePrefix = "chatpeer:"
    private var entries: [String: (peer: Peer, message: Message, use: Int)] = [:]
    private var use = 0
    static let entryLimit = 4096

    static func owns(_ name: String) -> Bool {
        name.hasPrefix("peer:") || name.hasPrefix("peerContent:") || name.hasPrefix(messagePrefix)
    }

    static func name(_ peer: Peer, message: Message?) -> String {
        guard let message, !((peer as? TelegramUser).map { $0.firstName == nil && $0.lastName == nil } ?? false) else { return LoomPeerAvatars.name(peer.id) }
        return "\(messagePrefix)\(peer.id.toInt64()):\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)"
    }

    func register(_ peers: [Peer], account: Account) {
        if source == nil || self.account !== account {
            source = LoomPeerAvatars(account: account, fallback: nil, placeholderFont: ChatLoomDrawnRowChrome.avatarFont)
            self.account = account
            entries.removeAll()
        }
        if !peers.isEmpty { source?.update(peers) }
    }

    func register(_ avatars: [ChatLoomDrawnRowChrome.Avatar], account: Account) {
        register(avatars.map(\.peer), account: account)
        for avatar in avatars where avatar.name.hasPrefix(Self.messagePrefix) {
            guard let message = avatar.message else { continue }
            use += 1
            entries[avatar.name] = (avatar.peer, message, use)
        }
        if entries.count > Self.entryLimit {
            let oldest = entries.sorted { $0.value.use < $1.value.use }.prefix(entries.count - Self.entryLimit * 3 / 4)
            for (name, _) in oldest { entries.removeValue(forKey: name) }
        }
    }

    private static func signal(_ peer: Peer, message: Message, account: Account, size: CGSize, scale: CGFloat) -> Signal<(CGImage?, Bool), NoError> {
        if let emptyAvatar = peer.emptyAvatar {
            return generateEmptyPhoto(size, type: emptyAvatar, bubble: false) |> map { ($0, false) }
        }
        let isForum = peer.isForumOrMonoForum || peer is TelegramCommunity
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), message, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: ChatLoomDrawnRowChrome.avatarFont(size), synchronousLoad: false, disableForum: !isForum)
    }

    func handles(_ name: String) -> Bool {
        Self.owns(name) || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard Self.owns(name) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        if name.hasPrefix(Self.messagePrefix) {
            guard let entry = entries[name], let account else {
                update(nil, false)
                return nil
            }
            let disposable = (Self.signal(entry.peer, message: entry.message, account: account, size: size, scale: scale) |> deliverOnMainQueue).start(next: { image, animated in
                update(image, animated)
            })
            return LoomImageRequest { disposable.dispose() }
        }
        guard let source else {
            update(nil, false)
            return nil
        }
        return source.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

struct ChatLoomDrawnRowChrome {
    static func statusImage(_ peer: Peer, color: NSColor) -> CGImage? {
        if peer.isVerified {
            return theme.icons.verifyDialog
        } else if peer.isScam {
            return theme.icons.scam
        } else if peer.isFake {
            return theme.icons.fake
        } else if peer.isPremium {
            return theme.resourceCache.image(Int32(color.rgb + 1002), {
                generatePremium(false, color: color, small: true)
            })
        }
        return nil
    }

    struct Frames {
        let rowWidth: CGFloat
        let bubble: CGRect
        let content: CGRect
        let stamp: CGRect
    }

    struct Avatar {
        let peer: Peer
        var message: Message? = nil
        let name: String
        let frame: CGRect
        let border: CGFloat
        let borderColor: NSColor?
        var motion: ChatLoomDrawnCard.Keyframes? = nil
    }

    struct Clock {
        let frame: CGRect
        let face: CGImage
        let hour: CGImage
        let minute: CGImage
    }

    struct Button {
        let frame: CGRect
        let icon: CGImage
        let fill: NSColor?
        let blur: NSColor?
        let radius: CGFloat
    }

    struct Overlay {
        let button: Button
        let iconOrigin: CGPoint
        var loading = false
    }

    struct Dot {
        let frame: CGRect
        let color: NSColor
    }

    struct Counter {
        let text: String
        let origin: CGPoint
        let color: NSColor
        let size: CGFloat
    }

    struct Line {
        let frame: CGRect
        let color: NSColor
        let corners: (topLeading: CGFloat, topTrailing: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat)
    }

    struct Media {
        let kind: String
        let frame: CGRect
    }

    struct Badge {
        enum Artwork {
            case status(fileId: Int64, file: TelegramMediaFile?, color: NSColor)
            case effect(file: TelegramMediaFile, fallback: String)
        }

        let region: ChatLoomTextBubble.Region
        let frame: CGRect
        let artwork: Artwork

        func value(key: Int, account: Account?, images: ChatLoomBubbleImages) -> Value {
            var fields: [String: Value] = [
                "id": .string(ChatLoomDrawnRowChrome.badgePressID(region, key: key)),
                "x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height)
            ]
            switch artwork {
            case let .status(fileId, file, color):
                fields["color"] = .string(ChatLoomTextBubble.color(color))
                let size = frame.size
                if let file, !file.isAnimatedSticker, !file.isVideoSticker, !file.isVideo, let account,
                   let name = images.sticker(file, account: account, size: size) {
                    fields["image"] = .string(name)
                    if file.paintToText { fields["tint"] = fields["color"] }
                } else {
                    let source = TextInputTextCustomEmojiAttribute(fileId: fileId, file: file, emoji: "")
                    let id = ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(source)), textColor: color,
                                                               policy: .playCount(2), checkStatus: true)
                    fields["emoji"] = id.map(Value.string)
                }
            case let .effect(file, fallback):
                let image = account.flatMap { images.sticker(file, account: $0, size: CGSize(width: 12, height: 12), fallback: fallback) }
                fields["image"] = image.map(Value.string)
                fields["fallback"] = .string(fallback)
            }
            return .record(LoomRecord(fields))
        }
    }

    struct FactCheck {
        let frame: CGRect
        let color: NSColor
        let bar: CGImage
        let barSize: CGSize
        let what: CGRect
        let whatColor: NSColor
        let textOrigin: CGPoint
        let textSize: CGSize
        let mask: CGImage?
        let separator: CGRect?
        let separatorColor: NSColor
        let arrow: ChatLoomTextBubble.Check?
        let revealed: Bool
    }

    struct SideSegment {
        let icon: CGImage?
        let iconFrame: CGRect
        let spinner: CGRect?
        let color: NSColor
    }

    struct SideAction {
        let frame: CGRect
        let segments: [SideSegment]
        let dividers: [CGRect]
        let dividerColor: NSColor
    }

    struct Slots {
        var sending: CGRect?
        var failed: CGRect?
        var effect: CGRect?
    }

    struct DrawnText {
        enum Role { case name, forward, badge, time, other }
        let frame: CGRect
        let layout: ChatDrawnSelectableText
        let role: Role
        let selectable: Bool
    }

    struct Admitted {
        let value: Value
        let registrations: [ChatLoomTextBubble.Registration]
        let cost: Int
        let links: [String: ChatLoomTextBubble.Link]
        let regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)]
        let families: ChatLoomBubbleFamilies
    }

    static let sourcePrefix = "chatchrome:"

    var parts: [ChatLoomTextBubble.Part] = []
    var marks: [ChatLoomTextBubble.Check] = []
    var under: [ChatLoomTextBubble.Check] = []
    var boxes: [ChatLoomTextBubble.Box] = []
    var media: [Media] = []
    var badges: [Badge] = []
    var avatars: [Avatar] = []
    var lines: [Line] = []
    var clock: Clock?
    var share: Button?
    var overlay: Overlay?
    var dots: [Dot] = []
    var spinners: [Dot] = []
    var counter: Counter?
    var overlaySpinner: Dot?
    var factCheck: FactCheck?
    var sideAction: SideAction?
    var regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = []
    var families: ChatLoomBubbleFamilies = []
    var slots = Slots()
    var shift: CGFloat = 0
    var stamp: CGRect = .zero
    weak var account: Account?

    var texts: [DrawnText] {
        parts.map { part in
            let layout = part.text.layout
            let frame = CGRect(origin: part.text.origin, size: layout.layoutSize)
            switch part.suffix {
            case "ln", "cv": return DrawnText(frame: frame, layout: layout, role: .name, selectable: true)
            case "lb": return DrawnText(frame: frame, layout: layout, role: .badge, selectable: true)
            case "lf", "cf": return DrawnText(frame: frame, layout: layout, role: .forward, selectable: true)
            case "ld": return DrawnText(frame: stamp, layout: layout, role: .time, selectable: false)
            default: return DrawnText(frame: frame, layout: layout, role: .other, selectable: false)
            }
        }
    }

    var isEmpty: Bool {
        parts.isEmpty && marks.isEmpty && under.isEmpty && boxes.isEmpty && media.isEmpty && badges.isEmpty && avatars.isEmpty && lines.isEmpty
            && clock == nil && share == nil && overlay == nil && dots.isEmpty && spinners.isEmpty && factCheck == nil && sideAction == nil && counter == nil
    }

    var peers: [Peer] { avatars.map(\.peer) }

    var pictures: [CGImage] {
        var result: [CGImage] = marks.map(\.image) + under.map(\.image)
        result += boxes.compactMap { $0.bar?.image }
        if let clock { result += [clock.face, clock.hour, clock.minute] }
        if let share { result.append(share.icon) }
        if let overlay { result.append(overlay.button.icon) }
        if let factCheck {
            result.append(factCheck.bar)
            if let arrow = factCheck.arrow { result.append(arrow.image) }
            if let mask = factCheck.mask { result.append(mask) }
        }
        if let sideAction { result += sideAction.segments.compactMap(\.icon) }
        return result
    }

    static func avatarFont(_ size: CGSize) -> NSFont {
        switch size.width {
        case 36: return .avatar(.title)
        case ChatHistoryMetrics.inlineAvatarSize: return .avatar(8)
        case 14: return .avatar(6)
        default: return .avatar(size.height / 3 + 3)
        }
    }

    @inline(__always)
    static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    static let topicSuffix = "ct"
    static let topicPressScale: CGFloat = 1.03

    static func topicPressId(_ key: Int) -> String {
        "\(topicSuffix)\(key)"
    }

    static let buttonPressScale: CGFloat = 1.03
    static let sharePressPrefix = "csh"
    static let overlayPressPrefix = "cov"

    static func badgePressID(_ region: ChatLoomTextBubble.Region, key: Int) -> String {
        "badge-\(region.rawValue)-\(key)"
    }

    static func pressId(_ region: ChatLoomTextBubble.Region?, key: Int) -> String? {
        switch region {
        case .replyInfo?: return "reply-info-\(key)"
        case .topic?: return topicPressId(key)
        case .status?, .verification?, .effect?:
            return region.map { badgePressID($0, key: key) }
        case .share?: return "\(sharePressPrefix)\(key)"
        case .commentsOverlay?: return "\(overlayPressPrefix)\(key)"
        default: return nil
        }
    }

    static func topicLegacy(tag: String?) -> ChatLoomDrawnHostText.Legacy {
        ChatLoomDrawnHostText.Legacy(emojiPolicy: .playCount(2), emojiOffset: CGPoint(x: 6, y: 2), emojiMinWidth: 0, emojiInset: 2,
                                     emojiTextColor: theme.colors.accent, emojiTag: tag)
    }

    struct Plain {
        var account: Account?
        var shift: CGFloat
        var stamp: CGRect
        var slots: Slots
        var secret: Bool
        var clock: (face: CGImage, hour: CGImage, minute: CGImage)?
        var failed: CGImage?
    }

    static func clockIcons(_ presentation: TelegramPresentationTheme, bubbled: Bool, incoming: Bool) -> (face: CGImage, hour: CGImage, minute: CGImage) {
        let icons = presentation.icons
        if !bubbled { return (icons.chatSendingOutFrame, icons.chatSendingOutHour, icons.chatSendingOutMin) }
        return incoming ? (icons.chatSendingInFrame_incoming, icons.chatSendingInHour_incoming, icons.chatSendingInMin_incoming)
            : (icons.chatSendingInFrame_outgoing, icons.chatSendingInHour_outgoing, icons.chatSendingInMin_outgoing)
    }

    static func plain(_ input: Plain) -> Self? {
        var chrome = Self()
        chrome.account = input.account
        chrome.shift = input.shift
        chrome.stamp = input.stamp
        chrome.slots = input.slots
        if input.secret {
            chrome.families.insert(.secret)
        }
        if let rect = chrome.slots.sending {
            guard valid(rect), let clock = input.clock else { return nil }
            chrome.clock = Clock(frame: rect, face: clock.face, hour: clock.hour, minute: clock.minute)
            chrome.regions.append((.sending, rect))
            chrome.families.insert(.sending)
        }
        if let rect = chrome.slots.failed {
            guard valid(rect), let failed = input.failed else { return nil }
            chrome.marks.append(ChatLoomTextBubble.Check(image: failed, frame: rect))
            chrome.regions.append((.failed, rect))
            chrome.families.insert(.sending)
        }
        return chrome
    }

    mutating func merge(_ other: Self) {
        parts += other.parts
        marks += other.marks
        under += other.under
        boxes += other.boxes
        lines += other.lines
        regions += other.regions
        families.formUnion(other.families)
    }

    enum Status {
        case image(CGImage, CGRect, CGRect)
        case hosted(CGRect)
    }

    static var revealImages: [String: CGImage] = [:]

    static func factCheckRevealImage(color: NSColor, revealed: Bool) -> CGImage? {
        let key = "\(color.argb):\(revealed)"
        if let cached = revealImages[key] { return cached }
        let draw: (CGSize, CGContext) -> Void = { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(2.0)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.beginPath()
            context.move(to: CGPoint(x: 1.0, y: 1.0))
            context.addLine(to: CGPoint(x: size.width / 2.0, y: size.height - 2.0))
            context.addLine(to: CGPoint(x: size.width - 1.0, y: 1.0))
            context.strokePath()
        }
        let image = revealed ? generateImage(CGSize(width: 15.0, height: 9.0), contextGenerator: draw) : generateImage(CGSize(width: 15.0, height: 9.0), rotatedContext: draw)
        if revealImages.count > 32 { revealImages.removeAll() }
        revealImages[key] = image
        return image
    }

    static var maskImages: [String: CGImage] = [:]

    static func factCheckMask(size: NSSize) -> CGImage? {
        let key = "\(size.width)x\(size.height)"
        if let cached = maskImages[key] { return cached }
        let image = generateImage(size, rotatedContext: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            var locations: [CGFloat] = [0.0, 0.7, 1.0]
            let colors: [CGColor] = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0.0).cgColor, NSColor.white.withAlphaComponent(0.0).cgColor]
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
            context.setBlendMode(.copy)
            context.clip(to: CGRect(origin: CGPoint(x: 0, y: 35), size: CGSize(width: size.width, height: size.height)))
            context.drawLinearGradient(gradient, start: CGPoint(x: size.width - size.width / 3, y: 0.0), end: CGPoint(x: size.width, y: 0.0), options: CGGradientDrawingOptions())
        })
        if maskImages.count > 32 { maskImages.removeAll() }
        maskImages[key] = image
        return image
    }

    static func addFactCheck(_ layout: FactCheckMessageLayout, frame: CGRect, scale: CGFloat, into chrome: inout Self) -> Bool {
        let full = layout.revealed || layout.text.lines.count <= 2
        guard valid(frame) else { return false }
        let main = layout.presentation.activity.main
        let title = layout.title.layoutSize
        let text = layout.text.layoutSize
        let barSize = CGSize(width: 3, height: title.height + text.height + 200)
        guard let bar = ChatLoomReplyBar.image(colors: layout.presentation.activity, size: barSize, scale: scale) else { return false }
        func part(_ suffix: String, _ layout: TextViewLayout, _ origin: CGPoint) -> Bool {
            guard let used = ChatLoomTextBubble.textFamilies(layout) else { return false }
            let rect = CGRect(origin: CGPoint(x: frame.minX + origin.x, y: frame.minY + origin.y), size: layout.layoutSize)
            guard valid(rect) else { return false }
            chrome.families.formUnion(used)
            chrome.parts.append(ChatLoomTextBubble.Part(suffix: suffix, text: ChatLoomTextBubble.Text(layout, drawingSize: layout.layoutSize, origin: rect.origin)))
            return true
        }
        guard part("fct", layout.title, CGPoint(x: 10, y: 2)) else { return false }
        let what = layout.whatThisLayout.layoutSize
        let whatBox = CGRect(x: 10 + title.width + 6, y: 4, width: what.width + 6, height: what.height + 2)
        let whatInner = CGRect(origin: .zero, size: whatBox.size).focus(what)
        guard part("fcw", layout.whatThisLayout, CGPoint(x: whatBox.minX + whatInner.minX, y: whatBox.minY + whatInner.minY)) else { return false }
        guard part("fcx", layout.text, CGPoint(x: 10, y: 2 + title.height)) else { return false }
        let textMaxY = 2 + title.height + text.height
        var separator: CGRect?
        if let clarification = layout.clarification {
            separator = CGRect(x: 10, y: textMaxY + 5, width: frame.width - 20, height: .borderSize)
            guard part("fcc", clarification, CGPoint(x: 10, y: textMaxY + 10)) else { return false }
        }
        var arrow: ChatLoomTextBubble.Check?
        if layout.text.lines.count > 2 {
            guard let image = factCheckRevealImage(color: main, revealed: layout.revealed) else { return false }
            let control = CGRect(x: frame.width - 15 - 10, y: frame.height - 15 - 2, width: 15, height: 15)
            let icon = CGRect(origin: .zero, size: control.size).focus(image.backingSize)
            arrow = ChatLoomTextBubble.Check(image: image, frame: icon.offsetBy(dx: control.minX, dy: control.minY))
        }
        var mask: CGImage?
        if !full {
            guard let image = factCheckMask(size: text) else { return false }
            mask = image
        }
        chrome.factCheck = FactCheck(frame: frame, color: main.withAlphaComponent(0.1), bar: bar, barSize: barSize,
                                     what: whatBox, whatColor: main.withAlphaComponent(0.2), textOrigin: CGPoint(x: 10, y: 2 + title.height),
                                     textSize: text, mask: mask, separator: separator, separatorColor: main.withAlphaComponent(0.2), arrow: arrow,
                                     revealed: layout.revealed)
        chrome.regions.append((.factCheck, frame))
        return true
    }

    static let sideActionHeight: CGFloat = 32

    static func sideActionSegmentWidth(_ button: ChatCustomSideAction.Button) -> CGFloat {
        let text = (button.label as NSString).size(withAttributes: [.font: NSFont.medium(.text)]).width
        return ceil(14 * 2 + 16 + 6 + text)
    }

    static func sideActionSize(_ action: ChatCustomSideAction) -> CGSize {
        let width = action.buttons.reduce(0) { $0 + sideActionSegmentWidth($1) }
        return CGSize(width: max(sideActionHeight, width), height: sideActionHeight)
    }

    struct Comments {
        let titles: [ChatDrawnSelectableText]
        let titleSize: CGSize
        let peers: [Peer]
        let hasUnread: Bool
        let isLoading: Bool
        let drawBorder: Bool
        let bubbleMode: Bool
        var text: String? = nil
    }

    mutating func addComments(_ data: Comments, frame: CGRect) -> Bool {
        Self.addComments(data, frame: frame, into: &self)
    }

    mutating func addComments(_ data: Comments, bubble: CGRect, incoming: Bool) -> Bool {
        let height = ChatHistoryMetrics.channelCommentsBubbleHeight
        let frame = CGRect(x: bubble.minX, y: bubble.maxY - height, width: bubble.width, height: height)
        let tail = ChatCompactRowGeometry.additionInset
        return Self.addComments(data, frame: frame, bodyInset: (incoming ? tail : 0, incoming ? 0 : tail), into: &self)
    }

    static func addComments(_ data: Comments, frame: CGRect, bodyInset: (leading: CGFloat, trailing: CGFloat) = (0, 0), into chrome: inout Self) -> Bool {
        guard valid(frame) else { return false }
        let body = CGRect(x: frame.minX + bodyInset.leading, y: frame.minY, width: frame.width - bodyInset.leading - bodyInset.trailing, height: frame.height)
        let mode = data.bubbleMode
        let bounds = CGRect(origin: .zero, size: frame.size)
        func place(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: frame.minX, dy: frame.minY) }

        if data.drawBorder {
            chrome.boxes.append(ChatLoomTextBubble.Box(frame: place(CGRect(x: bodyInset.leading, y: 0, width: body.width, height: .borderSize)),
                                                       color: theme.colors.accentIconBubble_incoming.withAlphaComponent(0.15), radius: 0, bar: nil))
        }
        let peers = data.peers
        if peers.isEmpty {
            let icon = theme.icons.channel_comments_bubble
            var rect = bounds.focus(icon.backingSize)
            rect.origin.x = mode ? 13 + 6 : 0
            chrome.marks.append(ChatLoomTextBubble.Check(image: ChatLoomDrawnPoll.flippedBlock(icon) ?? icon, frame: place(rect)))
        } else {
            var container = bounds.focus(NSMakeSize(22 * 3, 22))
            container.origin.x = mode ? 13 + 6 : 0
            for (index, peer) in peers.enumerated() {
                let rect = CGRect(x: container.minX + CGFloat(index) * 18, y: container.minY, width: 22, height: 22)
                chrome.avatars.append(Avatar(peer: peer, name: LoomPeerAvatars.contentName(peer.id, size: 22, inset: 3, clipped: index != 0),
                                             frame: place(rect), border: 0, borderColor: nil))
            }
        }

        let titles = data.titles
        var area: CGRect
        if peers.isEmpty {
            area = bounds.focus(theme.icons.channel_comments_bubble.backingSize)
        } else if peers.count == 1 {
            area = bounds.focus(NSMakeSize(24, 22))
        } else {
            area = bounds.focus(NSMakeSize(22 + (17 * CGFloat(peers.count - 1)), 22))
        }
        area.origin.x = mode ? 18 + 6 : 5
        var text = bounds.focus(data.titleSize)
        text.origin.x = area.maxX + 6
        text.origin.y -= 1
        var position = text.origin
        if let string = data.text {
            let origin = place(CGRect(origin: position, size: data.titleSize)).origin
            guard valid(CGRect(origin: origin, size: data.titleSize)) else { return false }
            chrome.counter = Counter(text: string, origin: origin, color: theme.colors.accentIcon, size: FontSize.title)
        } else {
            for (index, layout) in titles.enumerated() {
                guard let used = ChatLoomTextBubble.textFamilies(layout) else { return false }
                let origin = place(CGRect(origin: position, size: layout.layoutSize)).origin
                guard valid(CGRect(origin: origin, size: layout.layoutSize)) else { return false }
                chrome.families.formUnion(used)
                chrome.parts.append(ChatLoomTextBubble.Part(suffix: "cc\(index)", text: ChatLoomTextBubble.Text(layout, drawingSize: layout.layoutSize, origin: origin)))
                position.x += max(layout.layoutSize.width, 4)
            }
        }

        let arrow = theme.icons.channel_comments_bubble_next
        let arrowSize = arrow.backingSize
        if data.isLoading {
            var spin = bounds.focus(NSMakeSize(16, 16))
            spin.origin.x = frame.width - arrowSize.width - (mode ? 6 : 0)
            chrome.spinners.append(Dot(frame: place(spin), color: theme.colors.accentIcon))
        } else if mode {
            let arrowRect = CGRect(x: frame.width - arrowSize.width - 6, y: round((frame.height - arrowSize.height) / 2), width: arrowSize.width, height: arrowSize.height)
            chrome.marks.append(ChatLoomTextBubble.Check(image: arrow, frame: place(arrowRect)))
        }

        if data.hasUnread {
            let lastX = titles.isEmpty ? 0 : text.origin.x + titles.reduce(0) { $0 + max($1.layoutSize.width, 4) }
            let dot = CGRect(x: lastX + 6, y: round((frame.height - 6) / 2) + 1, width: 6, height: 6)
            chrome.dots.append(Dot(frame: place(dot), color: theme.colors.accentIcon))
        }
        chrome.regions.append((.comments, body))
        chrome.families.insert(.comments)
        return true
    }

    private static let shape = LoomShape.of(sorted: ["av", "boxes", "clock", "cm", "dots", "fc", "lines", "marks", "media", "op", "ospin", "overlay", "parts", "share", "side", "spins", "sx"])
    private static let avatarShape = LoomShape.of(sorted: ["bc", "bw", "h", "n", "p", "w", "x", "y"])
    private static let clockShape = LoomShape.of(sorted: ["f", "fh", "fw", "h", "hh", "hr", "hw", "hx", "hy", "mh", "mn", "mw", "mx", "my", "w", "x", "y"])
    private static let buttonShape = LoomShape.of(sorted: ["blur", "fill", "h", "hide", "i", "ih", "iw", "ix", "iy", "pid", "ps", "r", "w", "x", "y"])
    private static let dotShape = ChatLoomDrawnRecord.coloredRectShape
    private static let lineShape = LoomShape.of(sorted: ["bl", "br", "c", "h", "tl", "tr", "w", "x", "y"])
    private static let counterShape = LoomShape.of(sorted: ["c", "s", "t", "x", "y"])
    private static let factTextShape = LoomShape.of(sorted: ["ch", "cw", "m", "mh", "mw", "s", "x", "y"])
    private static let factShape = LoomShape.of(sorted: ["ar", "bh", "bi", "bw", "c", "cl", "h", "q", "r", "sep", "t", "tx", "w", "wb", "x", "y"])
    private static let sideSegmentShape = LoomShape.of(sorted: ["c", "i", "ih", "iw", "ix", "iy", "s", "sp", "tx", "ty"])
    private static let sideShape = LoomShape.of(sorted: ["divs", "h", "segs", "w", "x", "y"])

    static func source(_ kind: String, key: Int) -> String {
        "\(sourcePrefix)\(kind):\(key)"
    }

    func value(key: Int, spans: [Value], names: ArraySlice<String>) -> Value {
        guard !isEmpty, spans.count == parts.count, names.count == pictures.count else { return .null }
        var index = names.startIndex
        func next() -> Value {
            defer { index += 1 }
            return .string(names[index])
        }
        func button(_ button: Button, iconOrigin: CGPoint?, hide: Bool = false, press: ChatLoomTextBubble.Region) -> Value {
            let icon = button.icon.backingSize
            let origin = iconOrigin ?? CGRect(origin: .zero, size: button.frame.size).focus(icon).origin
            let pressId: Value
            if let id = Self.pressId(press, key: key) {
                pressId = .string(id)
            } else {
                pressId = .null
            }
            return .record(LoomRecord(shape: Self.buttonShape, values: [
                ChatLoomDrawnRecord.color(button.blur), ChatLoomDrawnRecord.color(button.fill), ChatLoomDrawnRecord.number(button.frame.height),
                .bool(hide), next(), ChatLoomDrawnRecord.number(icon.height), ChatLoomDrawnRecord.number(icon.width),
                ChatLoomDrawnRecord.number(origin.x), ChatLoomDrawnRecord.number(origin.y), pressId, ChatLoomDrawnRecord.number(Self.buttonPressScale),
                ChatLoomDrawnRecord.number(button.radius), ChatLoomDrawnRecord.number(button.frame.width),
                ChatLoomDrawnRecord.number(button.frame.minX), ChatLoomDrawnRecord.number(button.frame.minY)
            ]))
        }
        let markValues: [Value] = marks.map { mark in
            ChatLoomDrawnRecord.mark(next(), frame: mark.frame)
        }
        let underValues: [Value] = under.map { mark in
            ChatLoomDrawnRecord.mark(next(), frame: mark.frame.offsetBy(dx: shift, dy: 0))
        }
        let boxValues: [Value] = boxes.map { box in
            ChatLoomDrawnRecord.box(frame: box.frame, color: box.color, radius: box.radius,
                                    barName: box.bar == nil ? .null : next(), barFrame: box.bar?.frame ?? .zero)
        }
        var clockValue: Value = .null
        if let clock {
            let bounds = CGRect(origin: .zero, size: clock.frame.size)
            let face = clock.face.backingSize
            let hour = bounds.focus(clock.hour.backingSize)
            let minute = bounds.focus(clock.minute.backingSize)
            let f = next(), hr = next(), mn = next()
            clockValue = .record(LoomRecord(shape: Self.clockShape, values: [
                f, ChatLoomDrawnRecord.number(face.height), ChatLoomDrawnRecord.number(face.width), ChatLoomDrawnRecord.number(clock.frame.height),
                ChatLoomDrawnRecord.number(hour.height), hr, ChatLoomDrawnRecord.number(hour.width),
                ChatLoomDrawnRecord.number(hour.minX), ChatLoomDrawnRecord.number(hour.minY),
                ChatLoomDrawnRecord.number(minute.height), mn, ChatLoomDrawnRecord.number(minute.width),
                ChatLoomDrawnRecord.number(minute.minX), ChatLoomDrawnRecord.number(minute.minY),
                ChatLoomDrawnRecord.number(clock.frame.width), ChatLoomDrawnRecord.number(clock.frame.minX), ChatLoomDrawnRecord.number(clock.frame.minY)
            ]))
        }
        let shareValue = share.map { button($0, iconOrigin: nil, press: .share) } ?? .null
        let overlayValue = overlay.map { button($0.button, iconOrigin: $0.iconOrigin, hide: $0.loading, press: .commentsOverlay) } ?? .null
        func dot(_ dot: Dot) -> Value {
            .record(LoomRecord(shape: Self.dotShape, values: [
                ChatLoomDrawnRecord.color(dot.color), ChatLoomDrawnRecord.number(dot.frame.height), ChatLoomDrawnRecord.number(dot.frame.width),
                ChatLoomDrawnRecord.number(dot.frame.minX), ChatLoomDrawnRecord.number(dot.frame.minY)
            ]))
        }
        var routed: [String: (span: Value, origin: CGPoint)] = [:]
        var partValues: [Value] = []
        var overlayPartValues: [Value] = []
        for (part, span) in zip(parts, spans) {
            if part.suffix.hasPrefix("fc") || part.suffix.hasPrefix("sa") {
                routed[part.suffix] = (span, part.text.origin)
            } else if part.suffix.hasPrefix("co") {
                overlayPartValues.append(ChatLoomDrawnRecord.part(span, origin: part.text.origin))
            } else {
                var record = ChatLoomDrawnRecord.partRecord(span, origin: part.text.origin)
                if part.suffix == Self.topicSuffix {
                    record["ps"] = ChatLoomDrawnRecord.number(Self.topicPressScale)
                    record["id"] = .string(Self.topicPressId(key))
                }
                partValues.append(.record(record))
            }
        }
        var factValue: Value = .null
        if let fact = factCheck {
            let f = fact.frame
            let barName = next()
            let arrowName = fact.arrow.map { _ in next() }
            let maskName = fact.mask.map { _ in next() }
            let wb = ChatLoomDrawnRecord.coloredRect(fact.what.offsetBy(dx: f.minX, dy: f.minY), color: fact.whatColor)
            let t = routed["fct"].map { ChatLoomDrawnRecord.part($0.span, origin: $0.origin) } ?? .null
            let q = routed["fcw"].map { ChatLoomDrawnRecord.part($0.span, origin: $0.origin) } ?? .null
            let cl = routed["fcc"].map { ChatLoomDrawnRecord.part($0.span, origin: $0.origin) } ?? .null
            let tx: Value
            if let entry = routed["fcx"] {
                let origin = CGPoint(x: f.minX + fact.textOrigin.x, y: f.minY + fact.textOrigin.y)
                tx = .record(LoomRecord(shape: Self.factTextShape, values: [
                    ChatLoomDrawnRecord.number(max(0, f.maxY - origin.y)), ChatLoomDrawnRecord.number(fact.textSize.width),
                    maskName ?? .null, ChatLoomDrawnRecord.number(fact.textSize.height),
                    ChatLoomDrawnRecord.number(fact.textSize.width), entry.span,
                    ChatLoomDrawnRecord.number(origin.x), ChatLoomDrawnRecord.number(origin.y)
                ]))
            } else {
                tx = .null
            }
            let sep = fact.separator.map { ChatLoomDrawnRecord.coloredRect($0.offsetBy(dx: f.minX, dy: f.minY), color: fact.separatorColor) } ?? .null
            let ar: Value
            if let arrow = fact.arrow, let arrowName {
                ar = ChatLoomDrawnRecord.mark(arrowName, frame: arrow.frame.offsetBy(dx: f.minX, dy: f.minY))
            } else {
                ar = .null
            }
            factValue = .record(LoomRecord(shape: Self.factShape, values: [
                ar, ChatLoomDrawnRecord.number(fact.barSize.height), barName, ChatLoomDrawnRecord.number(fact.barSize.width),
                ChatLoomDrawnRecord.color(fact.color), cl, ChatLoomDrawnRecord.number(f.height), q, .bool(fact.revealed),
                sep, t, tx, ChatLoomDrawnRecord.number(f.width), wb,
                ChatLoomDrawnRecord.number(f.minX), ChatLoomDrawnRecord.number(f.minY)
            ]))
        }
        var sideValue: Value = .null
        if let side = sideAction {
            let f = side.frame
            var segs: [Value] = []
            segs.reserveCapacity(side.segments.count)
            for (index, segment) in side.segments.enumerated() {
                let icon = segment.icon.map { _ in next() } ?? .null
                let spinner = segment.spinner.map(ChatLoomDrawnRecord.rect) ?? .null
                let s: Value
                let tx: Value
                let ty: Value
                if let entry = routed["sa\(index)"] {
                    s = entry.span
                    tx = ChatLoomDrawnRecord.number(entry.origin.x - f.minX)
                    ty = ChatLoomDrawnRecord.number(entry.origin.y - f.minY)
                } else {
                    s = .null
                    tx = ChatLoomDrawnRecord.number(0)
                    ty = ChatLoomDrawnRecord.number(0)
                }
                segs.append(.record(LoomRecord(shape: Self.sideSegmentShape, values: [
                    ChatLoomDrawnRecord.color(segment.color), icon,
                    ChatLoomDrawnRecord.number(segment.iconFrame.height), ChatLoomDrawnRecord.number(segment.iconFrame.width),
                    ChatLoomDrawnRecord.number(segment.iconFrame.minX), ChatLoomDrawnRecord.number(segment.iconFrame.minY),
                    s, spinner, tx, ty
                ])))
            }
            let divs = side.dividers.map { ChatLoomDrawnRecord.coloredRect($0, color: side.dividerColor) }
            sideValue = .record(LoomRecord(shape: Self.sideShape, values: [
                .list(divs), ChatLoomDrawnRecord.number(f.height), .list(segs),
                ChatLoomDrawnRecord.number(f.width), ChatLoomDrawnRecord.number(f.minX), ChatLoomDrawnRecord.number(f.minY)
            ]))
        }
        let avatarValues: [Value] = avatars.reversed().map { avatar in
            var record = LoomRecord(shape: Self.avatarShape, values: [
                ChatLoomDrawnRecord.color(avatar.borderColor), ChatLoomDrawnRecord.number(avatar.border),
                ChatLoomDrawnRecord.number(avatar.frame.height), .string(avatar.name), .string("\(avatar.peer.id.toInt64())"),
                ChatLoomDrawnRecord.number(avatar.frame.width), ChatLoomDrawnRecord.number(avatar.frame.minX), ChatLoomDrawnRecord.number(avatar.frame.minY)
            ])
            if let motion = avatar.motion { record["kf"] = ChatLoomDrawnCard.keyframesValue(motion) }
            return .record(record)
        }
        let dotValues: [Value] = dots.map { dot in
            .record(LoomRecord(shape: Self.dotShape, values: [
                ChatLoomDrawnRecord.color(dot.color), ChatLoomDrawnRecord.number(dot.frame.height), ChatLoomDrawnRecord.number(dot.frame.width),
                ChatLoomDrawnRecord.number(dot.frame.minX), ChatLoomDrawnRecord.number(dot.frame.minY)
            ]))
        }
        let lineValues: [Value] = lines.map { line in
            .record(LoomRecord(shape: Self.lineShape, values: [
                ChatLoomDrawnRecord.number(line.corners.bottomLeading), ChatLoomDrawnRecord.number(line.corners.bottomTrailing),
                ChatLoomDrawnRecord.color(line.color), ChatLoomDrawnRecord.number(line.frame.height),
                ChatLoomDrawnRecord.number(line.corners.topLeading), ChatLoomDrawnRecord.number(line.corners.topTrailing),
                ChatLoomDrawnRecord.number(line.frame.width), ChatLoomDrawnRecord.number(line.frame.minX), ChatLoomDrawnRecord.number(line.frame.minY)
            ]))
        }
        let mediaValues: [Value] = media.map { item in
            ChatLoomDrawnRecord.media(Self.source(item.kind, key: key), frame: item.frame)
        }
        let counterValue: Value = counter.map { counter in
            .record(LoomRecord(shape: Self.counterShape, values: [
                ChatLoomDrawnRecord.color(counter.color), ChatLoomDrawnRecord.number(counter.size),
                .string(counter.text), ChatLoomDrawnRecord.number(counter.origin.x), ChatLoomDrawnRecord.number(counter.origin.y)
            ]))
        } ?? .null
        var record = LoomRecord(shape: Self.shape, values: [
            .list(avatarValues), .list(boxValues), clockValue, counterValue, .list(dotValues), factValue, .list(lineValues), .list(markValues), .list(mediaValues),
            .list(overlayPartValues), overlaySpinner.map(dot) ?? .null, overlayValue, .list(partValues), shareValue, sideValue,
            .list(spinners.map(dot)), ChatLoomDrawnRecord.number(shift)
        ])
        if !underValues.isEmpty { record["um"] = .list(underValues) }
        return .record(record)
    }

    func hostTexts(prefix: String, palette: Int) -> (batch: [(id: String, layout: LoomHostTextLayout)], links: [String: ChatLoomTextBubble.Link])? {
        let textUse = families.intersection([.links, .entities])
        var links: [String: ChatLoomTextBubble.Link] = [:]
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        for part in parts {
            let id = "\(prefix).\(part.suffix)"
            let use = part.suffix == Self.topicSuffix ? textUse.union(.richText) : textUse
            let table: (ranges: [(range: NSRange, target: String)], values: [String: ChatLoomTextBubble.Link])
            if textUse.contains(.links) {
                table = ChatLoomTextBubble.links(part.text.layout, prefix: id)
            } else {
                table = ([], [:])
            }
            guard let layout = ChatLoomTextBubble.hostLayout(part.text.layout, drawingSize: part.text.drawingSize, paletteIdentity: palette,
                                                             families: use, links: table.ranges) else { return nil }
            links.merge(table.values) { current, _ in current }
            batch.append((id: id, layout: layout))
        }
        return (batch, links)
    }

    func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages,
               remainingEntries: Int = .max, remainingCost: Int = .max) -> Admitted? {
        guard !isEmpty else {
            return Admitted(value: .null, registrations: [], cost: 0, links: [:], regions: regions, families: families)
        }
        guard let texts = hostTexts(prefix: prefix, palette: palette),
              case let .success(admitted) = ChatLoomAdmittedTexts.admit(texts.batch, in: registry, remainingEntries: remainingEntries, remainingCost: remainingCost) else { return nil }
        var committed = false
        defer {
            if !committed { admitted.unregister(from: registry) }
        }
        guard let spans = admitted.makeSpans(),
              let names = images.admit(pictures) else { return nil }
        if let account { images.chrome.register(avatars, account: account) }
        var published = value(key: key, spans: spans, names: names[...])
        if !badges.isEmpty, case var .record(record) = published {
            record["badges"] = .list(badges.map { $0.value(key: key, account: account, images: images) })
            published = .record(record)
        }
        committed = true
        return Admitted(value: published, registrations: admitted.registrations, cost: admitted.cost, links: texts.links, regions: regions, families: families)
    }

    mutating func addVerification(_ peer: Peer, message: Message?, color: NSColor, frame: CGRect) {
        guard let fileId = peer.verificationIconFileId else { return }
        let file = Self.statusFile(fileId, message: message)
        badges.append(.init(region: .verification, frame: frame, artwork: .status(fileId: fileId, file: file, color: color)))
    }

    static func statusFile(_ fileId: Int64, message: Message?) -> TelegramMediaFile? {
        message?.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
    }

    mutating func addEffectBadge(_ effect: AvailableMessageEffects.MessageEffect, row: any ChatHistoryMessageRow, frame: CGRect) -> Bool {
        let icon = row.context.reactions.available?.enabled.first(where: { $0.value.string == effect.emoticon })?.staticIcon
        guard effect.effectAnimation != nil || icon != nil else { return false }
        let file = icon?._parse() ?? effect.effectSticker._parse()
        badges.append(.init(region: .effect, frame: frame, artwork: .effect(file: file, fallback: effect.emoticon)))
        return true
    }

    static func control(source: String, owner: ChatLoomDrawnRows, size: NSSize) -> LoomNativeControl? {
        guard source.hasPrefix(sourcePrefix) else { return nil }
        let parts = source.dropFirst(sourcePrefix.count).split(separator: ":")
        guard parts.count == 2, let key = Int(parts[1]), let item = owner.rowItem?(key) as? ChatHistoryMessageRow else { return nil }
        let families = owner.registration(for: key)?.families ?? .chrome
        switch parts[0] {
        case "avatar":
            guard families.contains(.avatars) else { return nil }
            if let item = item as? ChatCompactStickerLocationRow {
                return ChatCompactStickerAvatarControl(item: item, owner: owner, key: key)
            }
            guard let item = item as? any ChatFloatingAvatarRow else { return nil }
            return ChatLoomChromeAvatarControl(item: item, owner: owner, key: key)
        default:
            return nil
        }
    }
}

protocol ChatCompactVerifiedRow: ChatHistoryMessageRow {
    var compactVerification: Peer? { get }
}

extension ChatCompactVerifiedRow {
    func openVerification() -> Bool {
        guard let peer = compactVerification else { return false }
        chatInteraction.openInfo(peer.id, peer.isChannel, nil, nil)
        return true
    }

}

final class ChatLoomChromeAvatarControl: LoomNativeControl {
    private let avatar: ChatAvatarView
    private weak var item: (any ChatFloatingAvatarRow)?
    private weak var owner: ChatLoomDrawnRows?
    private let key: Int

    init?(item: any ChatFloatingAvatarRow, owner: ChatLoomDrawnRows, key: Int) {
        guard item.peer != nil else { return nil }
        self.item = item
        self.owner = owner
        self.key = key
        avatar = ChatAvatarView(frame: NSMakeSize(36, 36).bounds)
        if let peer = item.peer {
            avatar.setPeer(item: item, peer: peer, storyStats: item.entry.additionalData.authorStoryStats, message: item.message)
        }
    }

    var view: NSView { avatar }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let current = owner?.rowItem?(key) as? any ChatFloatingAvatarRow, current !== item, let peer = current.peer else { return }
        item = current
        avatar.setPeer(item: current, peer: peer, storyStats: current.entry.additionalData.authorStoryStats, message: current.message)
    }
}

extension ChatLoomBubbleBackdrop {
    private static let clearImage: CGImage? = generateImage(NSMakeSize(1, 1), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: .zero, size: size))
    })

    static func list(width: CGFloat, height: CGFloat) -> Self? {
        guard width.isFinite, width > 0, let image = clearImage else { return nil }
        return Self(frame: CGRect(x: 0, y: 0, width: width, height: max(1, height)), fill: image, mask: image, slice: "stretch", assetScale: 1)
    }
}
