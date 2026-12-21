import InputDataUI
import Cocoa
import ChatCore
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import LoomAppKit; import Colors; import FoundationUtils
import TelegramUtils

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
    public static let topics = ChatLoomBubbleFamilies(rawValue: 1 << 50)
    public static let factCheck = ChatLoomBubbleFamilies(rawValue: 1 << 51)
    public static let chrome: ChatLoomBubbleFamilies = [.secret, .sending, .authorStatus, .effects, .avatars, .share, .psa, .comments, .via, .listMode, .topics, .factCheck]

    public static let chromeNames: [(String, ChatLoomBubbleFamilies)] = [
        ("secret", .secret), ("sending", .sending), ("authorStatus", .authorStatus), ("effects", .effects),
        ("avatars", .avatars), ("share", .share), ("psa", .psa), ("comments", .comments), ("via", .via), ("list", .listMode), ("topics", .topics), ("factCheck", .factCheck), ("chrome", .chrome)
    ]
}

public final class ChatLoomDrawnChromeAvatars: LoomImageSource {
    private var source: (any LoomPeerAvatarSource)?
    private weak var account: Account?
    private var fallback: LoomImageSource?

    public func attach(fallback: LoomImageSource?) -> LoomImageSource {
        if fallback !== self { self.fallback = fallback }
        return self
    }

    public static let messagePrefix = "chatpeer:"
    private var entries: [String: (peer: Peer, message: Message, use: Int)] = [:]
    private var use = 0
    public static let entryLimit = 4096

    public static func owns(_ name: String) -> Bool {
        name.hasPrefix("peer:") || name.hasPrefix(messagePrefix)
    }

    public static func name(_ peer: Peer, message: Message?) -> String {
        guard let message, !((peer as? TelegramUser).map { $0.firstName == nil && $0.lastName == nil } ?? false) else { return LoomPeerAvatars.name(peer.id) }
        return "\(messagePrefix)\(peer.id.toInt64()):\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)"
    }

    public func register(_ peers: [Peer], account: Account) {
        if source == nil || self.account !== account {
            source = LoomPeerAvatars.make(account: account, fallback: nil, placeholderFont: ChatLoomDrawnRowChrome.avatarFont)
            self.account = account
            entries.removeAll()
        }
        if !peers.isEmpty { source?.update(peers) }
    }

    public func register(_ avatars: [ChatLoomDrawnRowChrome.Avatar], account: Account) {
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

    public func handles(_ name: String) -> Bool {
        Self.owns(name) || fallback?.handles(name) == true
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard Self.owns(name) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        if name.hasPrefix(Self.messagePrefix) {
            guard let entry = entries[name], let account else {
                update(nil, false)
                return nil
            }
            let disposable = (ChatLoomDrawnRichImages.signal(entry.peer, message: entry.message, account: account, size: size, scale: scale,
                                                                         font: ChatLoomDrawnRowChrome.avatarFont(size)) |> deliverOnMainQueue).start(next: { image, animated in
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

    public func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

public struct ChatLoomDrawnRowChrome {
    public static func statusImage(_ peer: Peer, color: NSColor) -> CGImage? {
        if peer.isVerified {
            return theme.icons[.verifyDialog]
        } else if peer.isScam {
            return theme.icons[.scam]
        } else if peer.isFake {
            return theme.icons[.fake]
        } else if peer.isPremium {
            return theme.chat.premiumBadge(color)
        }
        return nil
    }

    public typealias Avatar = (peer: Peer, message: Message?, name: String, frame: CGRect)
    public typealias Clock = (frame: CGRect, face: CGImage, hour: CGImage, minute: CGImage)
    public typealias Button = (frame: CGRect, icon: CGImage, fill: NSColor?, blur: NSColor?, radius: CGFloat)

    public struct CommentsFooter {
        public let frame: CGRect
        public let bodyInset: (leading: CGFloat, trailing: CGFloat)
        public let data: Comments
        public let icon: CGImage
        public let arrow: CGImage
    }

    public struct Badge {
        public enum Artwork {
            case status(fileId: Int64, file: TelegramMediaFile?, color: NSColor)
            case effect(file: TelegramMediaFile, fallback: String)
        }

        public let region: ChatLoomTextBubble.Region
        public let frame: CGRect
        public let artwork: Artwork

        public func value(key: Int, account: Account?, images: ChatLoomBubbleImages) -> Value {
            var fields: [String: Value] = [
                "id": .string(ChatLoomDrawnRowChrome.badgePressID(region, key: key)),
                "x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height)
            ]
            switch artwork {
            case let .status(fileId, file, color):
                fields["color"] = .string(ChatLoomTextBubble.color(color))
                let size = frame.size
                if let file, let bundle = ChatLoomDrawnInlineEmoji.bundle(file, tint: file.paintToText ? color : nil) {
                    fields["emoji"] = .string(bundle)
                } else if let file, !file.isAnimatedSticker, !file.isVideoSticker, !file.isVideo, let account,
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
                if let bundle = ChatLoomDrawnInlineEmoji.bundle(file) {
                    fields["emoji"] = .string(bundle)
                } else {
                    let image = account.flatMap { images.sticker(file, account: $0, size: CGSize(width: 12, height: 12), fallback: fallback) }
                    if let image {
                        fields[images.isPendingSticker(image) ? "emoji" : "image"] = .string(image)
                    }
                }
                fields["fallback"] = .string(fallback)
            }
            return .record(LoomRecord(fields))
        }

        public init(region: ChatLoomTextBubble.Region, frame: CGRect, artwork: Artwork) {
            self.region = region
            self.frame = frame
            self.artwork = artwork
        }
    }

    public typealias DrawnText = ChatLoomDrawnTextSource

    public struct Admitted {
        public let value: Value
        public let registrations: [ChatLoomTextBubble.Registration]
        public let cost: Int
        public let links: [String: ChatLoomTextBubble.Link]
    }

    public static let sourcePrefix = "chatchrome:"

    public var parts: [ChatLoomTextBubble.Part] = []
    public var marks: [ChatLoomTextBubble.Check] = []
    public var under: [ChatLoomTextBubble.Check] = []
    public var boxes: [ChatLoomTextBubble.Box] = []
    public var hostedAvatars: [CGRect] = []
    public var badges: [Badge] = []
    public var avatars: [Avatar] = []
    public var lines: [(frame: CGRect, color: NSColor, corners: (topLeading: CGFloat, topTrailing: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat))] = []
    public var clock: Clock?
    public var share: Button?
    public var overlay: (button: Button, iconOrigin: CGPoint, loading: Bool)?
    public var comments: CommentsFooter?
    public var overlaySpinner: (frame: CGRect, color: NSColor)?
    public var visibility: LoomRecord?
    public var factCheck: LoomRecord?
    public var regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = []
    public var families: ChatLoomBubbleFamilies = []
    public var stamp: CGRect = .zero
    public weak var account: Account?

    public var texts: [DrawnText] {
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

    public var isEmpty: Bool {
        visibility == nil && parts.isEmpty && marks.isEmpty && under.isEmpty && boxes.isEmpty && hostedAvatars.isEmpty && badges.isEmpty && avatars.isEmpty && lines.isEmpty
            && clock == nil && share == nil && overlay == nil && overlaySpinner == nil && factCheck == nil && comments == nil
    }

    public var pictures: [CGImage] {
        var result: [CGImage] = marks.map(\.image) + under.map(\.image)
        if let clock { result += [clock.face, clock.hour, clock.minute] }
        if let share { result.append(share.icon) }
        if let overlay { result.append(overlay.button.icon) }
        if let comments { result += [comments.icon, comments.arrow] }
        return result
    }

    public static func avatarFont(_ size: CGSize) -> NSFont {
        switch size.width {
        case 36: return .avatar(.title)
        case ChatHistoryMetrics.inlineAvatarSize: return .avatar(8)
        case 14: return .avatar(6)
        default: return .avatar(size.height / 3 + 3)
        }
    }

    @inline(__always)
    public static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    public static let topicSuffix = "ct"
    public static let topicPressScale: CGFloat = 1.03

    public static func topicPressId(_ key: Int) -> String {
        "\(topicSuffix)\(key)"
    }

    public static let buttonPressScale: CGFloat = 1.03
    public static let sharePressPrefix = "csh"
    public static let overlayPressPrefix = "cov"

    public static func badgePressID(_ region: ChatLoomTextBubble.Region, key: Int) -> String {
        "badge-\(region.rawValue)-\(key)"
    }

    public static func pressId(_ region: ChatLoomTextBubble.Region?, key: Int) -> String? {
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

    public typealias Comments = (widths: [CGFloat], titleSize: CGSize, peers: [Peer], hasUnread: Bool, isLoading: Bool,
                                 drawBorder: Bool, bubbleMode: Bool, text: String)

    public mutating func addComments(_ data: Comments, frame: CGRect) -> Bool {
        Self.addComments(data, frame: frame, into: &self)
    }

    public mutating func addComments(_ data: Comments, bubble: CGRect, incoming: Bool) -> Bool {
        let height = ChatHistoryMetrics.channelCommentsBubbleHeight
        let frame = CGRect(x: bubble.minX, y: bubble.maxY - height, width: bubble.width, height: height)
        let tail = ChatCompactRowGeometry.additionInset
        return Self.addComments(data, frame: frame, bodyInset: (incoming ? tail : 0, incoming ? 0 : tail), into: &self)
    }

    public static func addComments(_ data: Comments, frame: CGRect, bodyInset: (leading: CGFloat, trailing: CGFloat) = (0, 0), into chrome: inout Self) -> Bool {
        guard valid(frame) else { return false }
        chrome.comments = CommentsFooter(frame: frame, bodyInset: bodyInset, data: data, icon: theme.icons[.channel_comments_bubble],
                                         arrow: theme.icons[.channel_comments_bubble_next])
        let body = CGRect(x: frame.minX + bodyInset.leading, y: frame.minY, width: frame.width - bodyInset.leading - bodyInset.trailing, height: frame.height)
        chrome.regions.append((.comments, body))
        chrome.families.insert(.comments)
        return true
    }

    private static let shape = LoomShape.of(sorted: ["av", "boxes", "clock", "dots", "fc", "lines", "marks", "media", "op", "ospin", "overlay", "parts", "share", "side", "spins", "sx"])
    private static let commentsShape = LoomShape.of(sorted: ["a", "ah", "av", "aw", "b", "bc", "bs", "c", "h", "i", "ih", "iw", "l", "ld", "m", "mx", "s", "t", "th", "tr", "tw", "u", "w", "ws", "x", "y"])
    private static let avatarShape = LoomShape.of(sorted: ["bc", "bw", "h", "n", "p", "w", "x", "y"])
    private static let clockShape = LoomShape.of(sorted: ["f", "fh", "fw", "h", "hh", "hr", "hw", "hx", "hy", "mh", "mn", "mw", "mx", "my", "w", "x", "y"])
    private static let buttonShape = LoomShape.of(sorted: ["blur", "fill", "h", "hide", "i", "ih", "iw", "ix", "iy", "pid", "ps", "r", "w", "x", "y"])
    private static let lineShape = LoomShape.of(sorted: ["bl", "br", "c", "h", "tl", "tr", "w", "x", "y"])
    public static func source(_ kind: String, key: Int) -> String {
        "\(sourcePrefix)\(kind):\(key)"
    }

    public func value(key: Int, spans: [Value], names: ArraySlice<String>) -> Value {
        guard !isEmpty, spans.count == parts.count, names.count == pictures.count else { return .null }
        var index = names.startIndex
        func next() -> Value {
            defer { index += 1 }
            return .string(names[index])
        }
        func button(_ button: Button, iconOrigin: CGPoint?, hide: Bool = false, press: ChatLoomTextBubble.Region) -> Value {
            let icon = button.icon.backingSize
            let origin = iconOrigin ?? CGRect(origin: .zero, size: button.frame.size).focus(icon).origin
            let pressId = Self.pressId(press, key: key).map(Value.string) ?? .null
            return .record(LoomRecord(shape: Self.buttonShape, values: [
                ChatLoomDrawnRecord.color(button.blur), ChatLoomDrawnRecord.color(button.fill), ChatLoomDrawnRecord.number(button.frame.height),
                .bool(hide), next(), ChatLoomDrawnRecord.number(icon.height), ChatLoomDrawnRecord.number(icon.width),
                ChatLoomDrawnRecord.number(origin.x), ChatLoomDrawnRecord.number(origin.y), pressId, ChatLoomDrawnRecord.number(Self.buttonPressScale),
                ChatLoomDrawnRecord.number(button.radius), ChatLoomDrawnRecord.number(button.frame.width),
                ChatLoomDrawnRecord.number(button.frame.minX), ChatLoomDrawnRecord.number(button.frame.minY)
            ]))
        }
        let markValues: [Value] = marks.map { mark in
            let value = ChatLoomDrawnRecord.mark(next(), frame: mark.frame)
            guard mark.flipY, case var .record(fields) = value else { return value }
            fields["flipY"] = .bool(true)
            return .record(fields)
        }
        let underValues: [Value] = under.map { mark in
            ChatLoomDrawnRecord.mark(next(), frame: mark.frame)
        }
        let boxValues: [Value] = boxes.map { box in
            ChatLoomDrawnRecord.box(frame: box.frame, color: box.color, radius: box.radius, bar: box.bar)
        }
        let clockValue: Value = clock.map { clock in
            let bounds = CGRect(origin: .zero, size: clock.frame.size)
            let face = clock.face.backingSize
            let hour = bounds.focus(clock.hour.backingSize)
            let minute = bounds.focus(clock.minute.backingSize)
            let f = next(), hr = next(), mn = next()
            return .record(LoomRecord(shape: Self.clockShape, values: [
                f, ChatLoomDrawnRecord.number(face.height), ChatLoomDrawnRecord.number(face.width), ChatLoomDrawnRecord.number(clock.frame.height),
                ChatLoomDrawnRecord.number(hour.height), hr, ChatLoomDrawnRecord.number(hour.width),
                ChatLoomDrawnRecord.number(hour.minX), ChatLoomDrawnRecord.number(hour.minY),
                ChatLoomDrawnRecord.number(minute.height), mn, ChatLoomDrawnRecord.number(minute.width),
                ChatLoomDrawnRecord.number(minute.minX), ChatLoomDrawnRecord.number(minute.minY),
                ChatLoomDrawnRecord.number(clock.frame.width), ChatLoomDrawnRecord.number(clock.frame.minX), ChatLoomDrawnRecord.number(clock.frame.minY)
            ]))
        } ?? .null
        let shareValue = share.map { button($0, iconOrigin: nil, press: .share) } ?? .null
        let overlayValue = overlay.map { button($0.button, iconOrigin: $0.iconOrigin, hide: $0.loading, press: .commentsOverlay) } ?? .null
        var fact = factCheck
        var partValues: [Value] = []
        var overlayPartValues: [Value] = []
        for (part, span) in zip(parts, spans) {
            if part.suffix.hasPrefix("fc") {
                let slot = part.suffix == "fcx" ? "tx" : part.suffix == "fcw" ? "q" : part.suffix == "fcc" ? "cl" : "t"
                if case var .record(label) = fact?[slot] {
                    label["s"] = span
                    fact?[slot] = .record(label)
                }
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
        let avatarValues: [Value] = avatars.reversed().map { avatar in
            let record = LoomRecord(shape: Self.avatarShape, values: [
                .null, .double(0),
                ChatLoomDrawnRecord.number(avatar.frame.height), .string(avatar.name), .string("\(avatar.peer.id.toInt64())"),
                ChatLoomDrawnRecord.number(avatar.frame.width), ChatLoomDrawnRecord.number(avatar.frame.minX), ChatLoomDrawnRecord.number(avatar.frame.minY)
            ])
            return .record(record)
        }
        let lineValues: [Value] = lines.map { line in
            .record(LoomRecord(shape: Self.lineShape, values: [
                ChatLoomDrawnRecord.number(line.corners.bottomLeading), ChatLoomDrawnRecord.number(line.corners.bottomTrailing),
                ChatLoomDrawnRecord.color(line.color), ChatLoomDrawnRecord.number(line.frame.height),
                ChatLoomDrawnRecord.number(line.corners.topLeading), ChatLoomDrawnRecord.number(line.corners.topTrailing),
                ChatLoomDrawnRecord.number(line.frame.width), ChatLoomDrawnRecord.number(line.frame.minX), ChatLoomDrawnRecord.number(line.frame.minY)
            ]))
        }
        let mediaValues: [Value] = hostedAvatars.map { frame in
            ChatLoomDrawnRecord.media(Self.source("avatar", key: key), frame: frame)
        }
        let commentsValue: Value = comments.map { footer in
            let data = footer.data
            let number = ChatLoomDrawnRecord.number
            let icon = next(), arrow = next()
            let avatars: [Value] = data.peers.reversed().map { .string("\($0.id.toInt64())") }
            let iconSize = footer.icon.backingSize, arrowSize = footer.arrow.backingSize
            return .record(LoomRecord(shape: Self.commentsShape, values: [
                arrow, number(arrowSize.height), .list(avatars), number(arrowSize.width), .bool(data.drawBorder),
                ChatLoomDrawnRecord.color(theme.colors.accentIconBubble_incoming.withAlphaComponent(0.15)), number(.borderSize),
                ChatLoomDrawnRecord.color(theme.colors.accentIcon), number(footer.frame.height), icon, number(iconSize.height), number(iconSize.width),
                number(footer.bodyInset.leading), .bool(data.isLoading), .bool(data.bubbleMode), ChatHistoryMetrics.current.comments, number(FontSize.title),
                .string(data.text), number(data.titleSize.height),
                number(footer.bodyInset.trailing), number(data.titleSize.width), .bool(data.hasUnread), number(footer.frame.width),
                .list(data.widths.map(number)), number(footer.frame.minX), number(footer.frame.minY)
            ]))
        } ?? .null
        var record = LoomRecord(shape: Self.shape, values: [
            .list(avatarValues), .list(boxValues), clockValue, .list([]), fact.map(Value.record) ?? .null, .list(lineValues), .list(markValues), .list(mediaValues),
            .list(overlayPartValues), overlaySpinner.map { ChatLoomDrawnRecord.coloredRect($0.frame, color: $0.color) } ?? .null, overlayValue, .list(partValues), shareValue, .null,
            .list([]), .double(0)
        ])
        if !underValues.isEmpty { record["um"] = .list(underValues) }
        if comments != nil { record["cmf"] = commentsValue }
        if var visibility {
            visibility["key"] = .int(key)
            record["visibility"] = .record(visibility)
        }
        return .record(record)
    }

    public func hostTexts(prefix: String, palette: Int) -> (batch: [(id: String, layout: LoomHostTextLayout)], links: [String: ChatLoomTextBubble.Link])? {
        let textUse = families.intersection([.links, .entities])
        var links: [String: ChatLoomTextBubble.Link] = [:]
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        for part in parts {
            let id = "\(prefix).\(part.suffix)"
            let use = part.suffix == Self.topicSuffix ? textUse.union(.richText) : textUse
            guard let layout = ChatLoomTextBubble.hostLayout(for: part.text, id: id, palette: palette, families: use,
                                                        links: &links) else { return nil }
            batch.append((id: id, layout: layout))
        }
        return (batch, links)
    }

    static func admitAttachment(_ chrome: Self?, key: Int, prefix: String, palette: Int, images: ChatLoomBubbleImages,
                                body: ChatLoomAdmittedTexts, links: inout [String: ChatLoomTextBubble.Link]) -> Admitted? {
        guard let chrome else { return emptyAdmission }
        guard let result = chrome.admit(key: key, prefix: "\(prefix).c", palette: palette, registry: body.registry, images: images,
                                        remainingEntries: body.remainingEntries - body.batch.count,
                                        remainingCost: body.remainingCost - body.cost) else { return nil }
        links.merge(result.links) { current, _ in current }
        return result
    }

    private static let emptyAdmission = Admitted(value: .null, registrations: [], cost: 0, links: [:])

    public func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages,
               remainingEntries: Int = .max, remainingCost: Int = .max) -> Admitted? {
        guard !isEmpty else { return Self.emptyAdmission }
        guard let texts = hostTexts(prefix: prefix, palette: palette),
              case let .success(admitted) = ChatLoomAdmittedTexts.admit(texts.batch, in: registry, remainingEntries: remainingEntries, remainingCost: remainingCost) else { return nil }
        var committed = false
        defer {
            if !committed { admitted.unregister(from: registry) }
        }
        guard let spans = admitted.makeSpans(),
              let names = images.admit(pictures) else { return nil }
        if let account {
            images.chrome.register(avatars, account: account)
            if let peers = comments?.data.peers, !peers.isEmpty { images.chrome.register(peers, account: account) }
        }
        var published = value(key: key, spans: spans, names: names[...])
        if !badges.isEmpty, case var .record(record) = published {
            record["badges"] = .list(badges.map { $0.value(key: key, account: account, images: images) })
            published = .record(record)
        }
        committed = true
        return Admitted(value: published, registrations: admitted.registrations, cost: admitted.cost, links: texts.links)
    }

    public mutating func addVerification(_ peer: Peer, message: Message?, color: NSColor, frame: CGRect) {
        guard let fileId = peer.verificationIconFileId else { return }
        let file = Self.statusFile(fileId, message: message)
        badges.append(.init(region: .verification, frame: frame, artwork: .status(fileId: fileId, file: file, color: color)))
    }

    public static func statusFile(_ fileId: Int64, message: Message?) -> TelegramMediaFile? {
        message?.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
    }

    public mutating func addEffectBadge(_ effect: AvailableMessageEffects.MessageEffect, row: any ChatHistoryMessageRow, frame: CGRect) -> Bool {
        let icon = row.context.reactions.available?.enabled.first(where: { $0.value.string == effect.emoticon })?.staticIcon
        guard effect.effectAnimation != nil || icon != nil else { return false }
        let file = icon?._parse() ?? effect.effectSticker._parse()
        badges.append(.init(region: .effect, frame: frame, artwork: .effect(file: file, fallback: effect.emoticon)))
        return true
    }

    public static func control(source: String, owner: ChatLoomDrawnRows, size: NSSize) -> LoomNativeControl? {
        guard source.hasPrefix(sourcePrefix) else { return nil }
        let parts = source.dropFirst(sourcePrefix.count).split(separator: ":")
        guard parts.count == 2, let key = Int(parts[1]), let item = owner.rowItem?(key) as? ChatHistoryMessageRow else { return nil }
        let families = owner.registration(for: key)?.families ?? .chrome
        switch parts[0] {
        case "avatar":
            guard families.contains(.avatars), let item = item as? any ChatFloatingAvatarRow else { return nil }
            return ChatDrawnRowsHooks.shared.makeAvatarControl(item, owner, key, size)
        default:
            return nil
        }
    }

    public init(families: ChatLoomBubbleFamilies = [], account: Account? = nil, stamp: CGRect = .zero) {
        self.families = families
        self.account = account
        self.stamp = stamp
    }
}

public protocol ChatCompactVerifiedRow: ChatHistoryMessageRow {
    var compactVerification: Peer? { get }
}

extension ChatCompactVerifiedRow {
    public func openVerification() -> Bool {
        guard let peer = compactVerification else { return false }
        chatInteraction.openInfo(peer.id, peer.isChannel, nil, nil)
        return true
    }

}
