import Foundation; import PlatformServices
import InputDataUI
import ChatCore
import InlineStickerLayer
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import Colors; import FoundationUtils
import TelegramUtils

extension ChatLoomBubbleFamilies {
    static let secret = ChatLoomBubbleFamilies(rawValue: 1 << 30)
    static let sending = ChatLoomBubbleFamilies(rawValue: 1 << 31)
    static let authorStatus = ChatLoomBubbleFamilies(rawValue: 1 << 32)
    static let effects = ChatLoomBubbleFamilies(rawValue: 1 << 33)
    static let avatars = ChatLoomBubbleFamilies(rawValue: 1 << 34)
    static let share = ChatLoomBubbleFamilies(rawValue: 1 << 35)
    static let psa = ChatLoomBubbleFamilies(rawValue: 1 << 36)
    static let comments = ChatLoomBubbleFamilies(rawValue: 1 << 37)
    static let via = ChatLoomBubbleFamilies(rawValue: 1 << 38)
    static let listMode = ChatLoomBubbleFamilies(rawValue: 1 << 39)
    static let factCheck = ChatLoomBubbleFamilies(rawValue: 1 << 51)
    static let chrome: ChatLoomBubbleFamilies = [.secret, .sending, .authorStatus, .effects, .avatars, .share, .psa, .comments, .via, .listMode, .factCheck]

    static let chromeNames: [(String, ChatLoomBubbleFamilies)] = [
        ("secret", .secret), ("sending", .sending), ("authorStatus", .authorStatus), ("effects", .effects),
        ("avatars", .avatars), ("share", .share), ("psa", .psa), ("comments", .comments), ("via", .via), ("list", .listMode), ("factCheck", .factCheck), ("chrome", .chrome)
    ]
}

final class ChatLoomDrawnChromeAvatars: ChatLoomFallbackImages {
    private var source: (any LoomPeerAvatarSource)?
    private weak var account: Account?
    var fallback: LoomImageSource?
    private let themed = ThemedImages()

    static let messagePrefix = "chatpeer:"
    private var entries: [String: (peer: EngineRawPeer, message: EngineRawMessage, use: Int)] = [:]
    private var use = 0
    static let entryLimit = 4096

    func owns(_ name: String) -> Bool {
        name.hasPrefix("peer:") || name.hasPrefix(Self.messagePrefix)
    }

    static func name(_ peer: EngineRawPeer, message: EngineRawMessage?) -> String {
        guard let message, !((peer as? TelegramUser).map { $0.firstName == nil && $0.lastName == nil } ?? false) else { return LoomPeerAvatars.name(peer.id) }
        return "\(messagePrefix)\(peer.id.toInt64()):\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)"
    }

    func register(_ peers: [EngineRawPeer], account: Account) {
        if source == nil || self.account !== account {
            source = LoomPeerAvatars.make(account: account, fallback: nil, placeholderFont: ChatLoomDrawnRowChrome.avatarFont)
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

    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.messagePrefix) {
            guard let entry = entries[name], let account else {
                update(nil, false)
                return nil
            }
            return themed.keep({ ChatLoomDrawnRichImages.signal(entry.peer, message: entry.message, account: account, size: size, scale: scale, font: ChatLoomDrawnRowChrome.avatarFont(size)) }, update: update)
        }
        guard let source else {
            update(nil, false)
            return nil
        }
        return source.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

struct ChatLoomDrawnRowChrome {
    static func statusImage(_ peer: EngineRawPeer, color: PlatformColor) -> LoomPixelImage? {
        PremiumStatusControl.badge(peer)?.image(color)
    }

    typealias Avatar = (peer: EngineRawPeer, message: EngineRawMessage?, name: String, frame: CGRect)
    typealias Clock = (frame: CGRect, face: LoomPixelImage, hour: LoomPixelImage, minute: LoomPixelImage)
    typealias Button = (frame: CGRect, icon: LoomPixelImage, fill: PlatformColor?, blur: PlatformColor?, radius: CGFloat)

    struct CommentsFooter {
        let frame: CGRect
        let bodyInset: (leading: CGFloat, trailing: CGFloat)
        let data: Comments
        let icon: LoomPixelImage
        let arrow: LoomPixelImage
    }

    struct Badge {
        enum Artwork {
            case status(fileId: Int64, file: TelegramMediaFile?, color: PlatformColor)
            case effect(file: TelegramMediaFile, fallback: String)
        }

        let region: ChatLoomTextBubble.Region
        let frame: CGRect
        let artwork: Artwork

        func value(key: Int, account: Account?, images: ChatLoomBubbleImages) -> Value {
            var facts = BadgeFacts(id: ChatLoomDrawnRowChrome.badgePressID(region, key: key))
            switch artwork {
            case let .status(fileId, file, color):
                facts.color = ChatLoomTextBubble.color(color)
                let size = frame.size
                if let file, let bundle = ChatLoomDrawnInlineEmoji.bundle(file, tint: file.paintToText ? color : nil) {
                    facts.emoji = bundle
                } else if let file, !file.isAnimatedSticker, !file.isVideoSticker, !file.isVideo, let account,
                   let name = images.sticker(file, account: account, size: size) {
                    facts.image = name
                    if file.paintToText { facts.tint = facts.color }
                } else {
                    let source = TextInputTextCustomEmojiAttribute(fileId: fileId, file: file, emoji: "")
                    facts.emoji = ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(source)), textColor: color,
                                                                    policy: .playCount(2), checkStatus: true)
                }
            case let .effect(file, fallback):
                if let bundle = ChatLoomDrawnInlineEmoji.bundle(file) {
                    facts.emoji = bundle
                } else if let image = account.flatMap({ images.sticker(file, account: $0, size: CGSize(width: 12, height: 12), fallback: fallback) }) {
                    if images.isPendingSticker(image) { facts.emoji = image } else { facts.image = image }
                }
                facts.fallback = fallback
            }
            return ChatLoomDrawnRecord.placed(frame, facts)
        }
    }

    typealias DrawnText = ChatLoomDrawnTextSource

    struct Admitted {
        let value: Value
        let registrations: [ChatLoomTextBubble.Registration]
        let cost: Int
        let links: [String: ChatLoomTextBubble.Link]
    }

    var parts: [ChatLoomTextBubble.Part] = []
    var marks: [ChatLoomTextBubble.Check] = []
    var under: [ChatLoomTextBubble.Check] = []
    var boxes: [ChatLoomTextBubble.Box] = []
    var sender: (avatar: Avatar, facts: LoomRecord)?
    var badges: [Badge] = []
    var avatars: [Avatar] = []
    var lines: [(frame: CGRect, color: PlatformColor, corners: (topLeading: CGFloat, topTrailing: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat))] = []
    var clock: Clock?
    var share: Button?
    var overlay: (button: Button, iconOrigin: CGPoint, loading: Bool)?
    var comments: CommentsFooter?
    var overlaySpinner: (frame: CGRect, color: PlatformColor)?
    var visibility: LoomRecord?
    var factCheck: LoomRecord?
    var regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = []
    var families: ChatLoomBubbleFamilies = []
    var stamp: CGRect = .zero
    weak var account: Account?

    var texts: [DrawnText] {
        parts.map { part in
            let layout = part.text.layout
            let frame = CGRect(origin: part.text.origin, size: layout.layoutSize)
            switch part.suffix {
            case "n": return DrawnText(frame: frame, layout: layout, role: .name, selectable: false)
            case "b": return DrawnText(frame: frame, layout: layout, role: .badge, selectable: false)
            case "ln", "cv": return DrawnText(frame: frame, layout: layout, role: .name, selectable: true)
            case "lb": return DrawnText(frame: frame, layout: layout, role: .badge, selectable: true)
            case "lf", "cf": return DrawnText(frame: frame, layout: layout, role: .forward, selectable: true)
            case "ld": return DrawnText(frame: stamp, layout: layout, role: .time, selectable: false)
            default: return DrawnText(frame: frame, layout: layout, role: .other, selectable: false)
            }
        }
    }

    var isEmpty: Bool {
        visibility == nil && parts.isEmpty && marks.isEmpty && under.isEmpty && boxes.isEmpty && sender == nil && badges.isEmpty && avatars.isEmpty && lines.isEmpty
            && clock == nil && share == nil && overlay == nil && overlaySpinner == nil && factCheck == nil && comments == nil
    }

    var pictures: [LoomPixelImage] {
        var result: [LoomPixelImage] = marks.map(\.image) + under.map(\.image)
        if let clock { result += [clock.face, clock.hour, clock.minute] }
        if let share { result.append(share.icon) }
        if let overlay { result.append(overlay.button.icon) }
        if let comments { result += [comments.icon, comments.arrow] }
        return result
    }

    static func avatarFont(_ size: CGSize) -> LoomFont {
        switch size.width {
        case 36, ChatHistoryMetrics.current.avatarSize: return .avatar(.title)
        case ChatHistoryMetrics.inlineAvatarSize: return .avatar(8)
        case 14: return .avatar(6)
        default: return .avatar(size.height / 3 + 3)
        }
    }

    static func badgePressID(_ region: ChatLoomTextBubble.Region, key: Int) -> String {
        "badge-\(region.rawValue)-\(key)"
    }

    static func pressId(_ region: ChatLoomTextBubble.Region?, key: Int) -> String? {
        switch region {
        case .replyInfo?: return "reply-info-\(key)"
        case .status?, .verification?, .effect?:
            return region.map { badgePressID($0, key: key) }
        case .share?, .commentsOverlay?: return region.map { "\($0.rawValue)-\(key)" }
        default: return nil
        }
    }

    static func region(id: String, key: Int) -> ChatLoomTextBubble.Region? {
        let suffix = "-\(key)"
        guard id.hasSuffix(suffix) else { return nil }
        let name = id.dropLast(suffix.count)
        return name == "reply-info" ? .replyInfo : ChatLoomTextBubble.Region(rawValue: String(name.hasPrefix("badge-") ? name.dropFirst(6) : name))
    }

    mutating func addShare(_ button: Button) {
        share = button
        families.insert(.share)
    }

    typealias Comments = (widths: [CGFloat], titleSize: CGSize, peers: [EngineRawPeer], hasUnread: Bool, isLoading: Bool,
                                 drawBorder: Bool, bubbleMode: Bool, text: String, width: CGFloat)

    mutating func addComments(_ data: Comments, content: CGRect, rowHeight: CGFloat) -> Bool {
        addComments(data, ["content": ChatLoomDrawnRecord.rect(content), "height": .double(rowHeight)])
    }

    mutating func addComments(_ data: Comments, bubble: CGRect, leading: Bool) -> Bool {
        addComments(data, ["bubble": ChatLoomDrawnRecord.rect(bubble), "leading": .bool(leading)])
    }

    private mutating func addComments(_ data: Comments, _ place: LoomRecord) -> Bool {
        let bar = CGSize(width: data.width, height: ChatHistoryMetrics.channelCommentsBubbleHeight)
        guard let plan = ChatHistoryStatus.plan("commentsBar", .record(place.merging(["bar": ChatHistoryStatus.size(bar)]))), let frame = ChatHistoryStatus.rect(plan["frame"]), ChatLoomDrawnChrome.valid(frame),
              let leading = plan["leading"]?.asFiniteDouble, let trailing = plan["trailing"]?.asFiniteDouble else { return false }
        comments = CommentsFooter(frame: frame, bodyInset: (leading, trailing), data: data, icon: theme.icons[.channel_comments_bubble],
                                  arrow: theme.icons[.channel_comments_bubble_next])
        families.insert(.comments)
        return true
    }

    private struct Facts: LoomEncodableRecord {
        let k: Int
        let av, boxes, lines, marks, op, parts: [Value]
        let sender: Value?
        let clock, fc, ospin, overlay, share, visibility: Value?
        let um, badges: [Value]?
        let cmf: Value?
    }

    private struct CommentsFacts: Encodable {
        let a, i, t: String
        let c, bc: String
        let aw, ah, iw, ih, bs, l, tr, s, tw, th: Double
        let b, ld, m, u: Bool
        let mx: Value
        let av: [String]
        let ws: [CGFloat]
    }

    private struct AvatarFacts: Encodable {
        let n, p: String
        var bw = 0.0
    }

    private struct ClockFacts: Encodable {
        let f, hr, mn: String
        let fw, fh, hx, hy, hw, hh, mx, my, mw, mh: Double
    }

    private struct ButtonFacts: Encodable {
        let blur, fill: String?
        let i: String
        let hide: Bool
        let ix, iy, iw, ih, r: Double
    }

    private struct LineFacts: Encodable {
        let c: String
        let tl, tr, bl, br: Double
    }

    private struct BadgeFacts: Encodable {
        let id: String
        var color, emoji, image, tint, fallback: String?
    }

    func value(key: Int, spans: [Value], names: ArraySlice<String>, badges: [Value] = []) -> Value {
        guard !isEmpty, spans.count == parts.count, names.count == pictures.count else { return .null }
        var index = names.startIndex
        func next() -> String {
            defer { index += 1 }
            return names[index]
        }
        func button(_ button: Button, iconOrigin: CGPoint?, hide: Bool = false) -> Value {
            let icon = button.icon.backingSize
            let origin = iconOrigin ?? CGRect(origin: .zero, size: button.frame.size).focus(icon).origin
            return ChatLoomDrawnRecord.placed(button.frame, ButtonFacts(
                blur: button.blur.map(ChatLoomTextBubble.color), fill: button.fill.map(ChatLoomTextBubble.color), i: next(), hide: hide,
                ix: origin.x, iy: origin.y, iw: icon.width, ih: icon.height, r: button.radius
            ))
        }
        let markValues = marks.map { ChatLoomDrawnRecord.mark(next(), frame: $0.frame, flipY: $0.flipY ? true : nil) }
        let underValues = under.map { ChatLoomDrawnRecord.mark(next(), frame: $0.frame) }
        let boxValues: [Value] = boxes.map { box in
            ChatLoomDrawnRecord.box(frame: box.frame, color: box.color, radius: box.radius, bar: box.bar)
        }
        let clockValue: Value? = clock.map { clock in
            let bounds = CGRect(origin: .zero, size: clock.frame.size), face = clock.face.backingSize
            let hour = bounds.focus(clock.hour.backingSize), minute = bounds.focus(clock.minute.backingSize)
            return ChatLoomDrawnRecord.placed(clock.frame, ClockFacts(
                f: next(), hr: next(), mn: next(), fw: face.width, fh: face.height, hx: hour.minX, hy: hour.minY, hw: hour.width, hh: hour.height,
                mx: minute.minX, my: minute.minY, mw: minute.width, mh: minute.height
            ))
        }
        let shareValue = share.map { button($0, iconOrigin: nil) }
        let overlayValue = overlay.map { button($0.button, iconOrigin: $0.iconOrigin, hide: $0.loading) }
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
                partValues.append(ChatLoomDrawnRecord.part(span, origin: part.text.origin, region: part.region))
            }
        }
        let avatarValues = avatars.reversed().map { avatar in
            ChatLoomDrawnRecord.placed(avatar.frame, AvatarFacts(n: avatar.name, p: "\(avatar.peer.id.toInt64())"))
        }
        let lineValues = lines.map { line in
            ChatLoomDrawnRecord.placed(line.frame, LineFacts(c: ChatLoomTextBubble.color(line.color), tl: line.corners.topLeading, tr: line.corners.topTrailing,
                                                             bl: line.corners.bottomLeading, br: line.corners.bottomTrailing))
        }
        let senderValue = sender.map { avatar, facts in
            Value.record(facts.merging(["key": .int(key), "image": .string(avatar.name), "lite": .bool(isLite(.animations)),
                                        "x": .double(avatar.frame.minX), "y": .double(avatar.frame.minY), "size": .double(avatar.frame.width)]))
        }
        let commentsValue: Value? = comments.map { footer in
            let data = footer.data, iconSize = footer.icon.backingSize, arrowSize = footer.arrow.backingSize
            let icon = next(), arrow = next()
            return ChatLoomDrawnRecord.placed(footer.frame, CommentsFacts(
                a: arrow, i: icon, t: data.text, c: ChatLoomTextBubble.color(theme.colors.accentIcon),
                bc: ChatLoomTextBubble.color(theme.colors.accentIconBubble_incoming.withAlphaComponent(0.15)),
                aw: arrowSize.width, ah: arrowSize.height, iw: iconSize.width, ih: iconSize.height, bs: CGFloat.borderSize,
                l: footer.bodyInset.leading, tr: footer.bodyInset.trailing, s: FontSize.title, tw: data.titleSize.width, th: data.titleSize.height,
                b: data.drawBorder, ld: data.isLoading, m: data.bubbleMode, u: data.hasUnread, mx: ChatHistoryMetrics.current.comments,
                av: data.peers.reversed().map { "\($0.id.toInt64())" }, ws: data.widths
            ))
        }
        var visibility = visibility
        visibility?["key"] = .int(key)
        return Facts(k: key, av: avatarValues, boxes: boxValues, lines: lineValues, marks: markValues, op: overlayPartValues,
                     parts: partValues, sender: senderValue, clock: clockValue, fc: fact.map(Value.record),
                     ospin: overlaySpinner.map { ChatLoomDrawnRecord.coloredRect($0.frame, color: $0.color) }, overlay: overlayValue, share: shareValue,
                     visibility: visibility.map(Value.record), um: underValues.isEmpty ? nil : underValues, badges: badges.isEmpty ? nil : badges,
                     cmf: commentsValue).loomValue
    }

    func hostTexts(prefix: String, palette: Int) -> (batch: [(id: String, layout: LoomHostTextLayout)], links: [String: ChatLoomTextBubble.Link])? {
        let textUse = families.intersection([.links, .entities])
        var links: [String: ChatLoomTextBubble.Link] = [:]
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        for part in parts {
            let id = "\(prefix).\(part.suffix)"
            guard let layout = ChatLoomTextBubble.hostLayout(for: part.text, id: id, palette: palette, families: textUse,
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

    func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages,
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
            images.chrome.register(sender.map { avatars + [$0.avatar] } ?? avatars, account: account)
            if let peers = comments?.data.peers, !peers.isEmpty { images.chrome.register(peers, account: account) }
        }
        let published = value(key: key, spans: spans, names: names[...], badges: badges.map { $0.value(key: key, account: account, images: images) })
        committed = true
        return Admitted(value: published, registrations: admitted.registrations, cost: admitted.cost, links: texts.links)
    }

    mutating func addVerification(_ peer: EngineRawPeer, message: EngineRawMessage?, color: PlatformColor, frame: CGRect) {
        guard let fileId = peer.verificationIconFileId else { return }
        let file = Self.statusFile(fileId, message: message)
        badges.append(.init(region: .verification, frame: frame, artwork: .status(fileId: fileId, file: file, color: color)))
        families.insert(.authorStatus)
    }

    mutating func addAuthorBadges(verification: EngineRawPeer?, verificationFrame: CGRect?, status: ChatCompactChrome.Header.Status?, statusFrame: CGRect?,
                                  message: EngineRawMessage?, incoming: Bool, bubbled: Bool, presentation: TelegramPresentationTheme) -> Bool {
        if let verification, let frame = verificationFrame {
            guard ChatLoomTextBubble.valid(frame) else { return false }
            addVerification(verification, message: message, color: ChatAuthorVerification.color(incoming: incoming, bubbled: bubbled, presentation: presentation), frame: frame)
        }
        if let status, let frame = statusFrame {
            guard ChatCompactRowHelpers.addStatus(status, frame: frame, message: message, to: &self) else { return false }
        }
        return true
    }

    static func statusFile(_ fileId: Int64, message: EngineRawMessage?) -> TelegramMediaFile? {
        message?.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
    }

    mutating func addEffectBadge(_ effect: AvailableMessageEffects.MessageEffect, row: any ChatHistoryMessageRow, frame: CGRect) {
        let icon = row.context.reactions.available?.enabled.first(where: { $0.value.string == effect.emoticon })?.staticIcon
        families.insert(.effects)
        if effect.effectAnimation != nil || icon != nil {
            let file = icon?._parse() ?? effect.effectSticker._parse()
            badges.append(.init(region: .effect, frame: frame, artwork: .effect(file: file, fallback: effect.emoticon)))
        } else {
            let layout = TelegramTextLayout(LoomCoreTextBackend.Label(effect.emoticon, font: .normal(10)))
            let origin = frame.offsetBy(dx: -1, dy: 0).focus(layout.layoutSize).origin
            parts.append(.init(suffix: "ce", text: .init(layout, drawingSize: layout.layoutSize, origin: origin), region: .effect))
        }
    }

    init(families: ChatLoomBubbleFamilies = [], account: Account? = nil, stamp: CGRect = .zero) {
        self.families = families
        self.account = account
        self.stamp = stamp
    }
}

protocol ChatCompactVerifiedRow: ChatHistoryMessageRow {
    var compactVerification: EngineRawPeer? { get }
}

extension ChatCompactVerifiedRow {
    func openVerification() -> Bool {
        guard let peer = compactVerification else { return false }
        chatInteraction.openInfo(peer.id, peer.isChannel, nil, nil)
        return true
    }

}
