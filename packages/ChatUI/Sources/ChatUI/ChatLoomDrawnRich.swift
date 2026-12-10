import Cocoa
import ChatHistoryModel
import ColorPalette
import InlineStickerLayer
import LoomCore
import LoomUI
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

extension ChatLoomBubbleFamilies {
    static let markup = ChatLoomBubbleFamilies(rawValue: 1 << 40)
    static let webpage = ChatLoomBubbleFamilies(rawValue: 1 << 41)
    static let contact = ChatLoomBubbleFamilies(rawValue: 1 << 42)
    static let invoice = ChatLoomBubbleFamilies(rawValue: 1 << 43)
    static let giveaway = ChatLoomBubbleFamilies(rawValue: 1 << 44)
    static let poll = ChatLoomBubbleFamilies(rawValue: 1 << 45)
    static let todo = ChatLoomBubbleFamilies(rawValue: 1 << 46)
    static let richDocument = ChatLoomBubbleFamilies(rawValue: 1 << 47)
    static let captions = ChatLoomBubbleFamilies(rawValue: 1 << 48)
    static let rich: ChatLoomBubbleFamilies = [.markup, .webpage, .contact, .invoice, .giveaway, .poll, .todo, .richDocument, .captions]

    static let richNames: [(String, ChatLoomBubbleFamilies)] = [
        ("markup", .markup), ("webpage", .webpage), ("contact", .contact), ("invoice", .invoice), ("giveaway", .giveaway),
        ("poll", .poll), ("todo", .todo), ("richdoc", .richDocument), ("captions", .captions), ("rich", .rich)
    ]
}

struct ChatLoomDrawnElement {
    enum Kind: String {
        case rect = "r"
        case circle = "c"
        case image = "i"
        case media = "m"
    }

    struct Corners: Equatable {
        var topLeading: CGFloat
        var topTrailing: CGFloat
        var bottomLeading: CGFloat
        var bottomTrailing: CGFloat

        init(_ topLeading: CGFloat, _ topTrailing: CGFloat, _ bottomLeading: CGFloat, _ bottomTrailing: CGFloat) {
            self.topLeading = topLeading
            self.topTrailing = topTrailing
            self.bottomLeading = bottomLeading
            self.bottomTrailing = bottomTrailing
        }

        var isUniform: Bool {
            topLeading == topTrailing && topLeading == bottomLeading && topLeading == bottomTrailing
        }
    }

    var kind: Kind
    var id: String
    var frame: CGRect
    var color: NSColor?
    var radius: CGFloat = 0
    var corners: Corners?
    var continuous = true
    var borderColor: NSColor?
    var borderWidth: CGFloat = 0
    var image: CGImage?
    var name: String?
    var mode = "stretch"
    var alpha: CGFloat = 1
    var material: NSColor?
    var animation: Double = 0
    var clip = false
    var custom: String?
    var extra: [String: Value] = [:]
    var overlay = false

    static func rect(_ id: String, _ frame: CGRect, color: NSColor, radius: CGFloat = 0) -> Self {
        Self(kind: .rect, id: id, frame: frame, color: color, radius: radius)
    }

    static func circle(_ id: String, _ frame: CGRect, color: NSColor?, border: NSColor? = nil, width: CGFloat = 0) -> Self {
        Self(kind: .circle, id: id, frame: frame, color: color, borderColor: border, borderWidth: width)
    }

    static func image(_ id: String, _ image: CGImage, _ frame: CGRect, mode: String = "stretch") -> Self {
        Self(kind: .image, id: id, frame: frame, image: image, mode: mode)
    }

    static func source(_ id: String, _ name: String, _ frame: CGRect, radius: CGFloat = 0, mode: String = "fill") -> Self {
        Self(kind: .image, id: id, frame: frame, radius: radius, name: name, mode: mode)
    }

    static func barBox(_ id: String, _ frame: CGRect, color: NSColor, radius: CGFloat, bar: CGImage?, barFrame: CGRect) -> Self {
        var element = Self(kind: .rect, id: id, frame: frame, color: color, radius: radius)
        element.custom = "rb"
        element.clip = true
        element.extra = [
            "bn": .string(bar.map(ChatLoomDrawnGeneratedImages.name) ?? ""), "bx": .double(Double(barFrame.minX)), "by": .double(Double(barFrame.minY)),
            "bbw": .double(Double(barFrame.width)), "bbh": .double(Double(barFrame.height))
        ]
        return element
    }

    static func media(_ id: String, kind: String, argument: String, _ frame: CGRect) -> Self {
        Self(kind: .media, id: id, frame: frame, name: "\(kind):\(argument)")
    }

    var images: [CGImage] {
        image.map { [$0] } ?? []
    }

    var valid: Bool {
        frame.minX.isFinite && frame.minY.isFinite && frame.width.isFinite && frame.height.isFinite
            && frame.width >= 0 && frame.height >= 0 && alpha.isFinite && radius.isFinite && borderWidth.isFinite
            && (image == nil || name == nil) && (kind != .media || name != nil) && (kind != .image || image != nil || name != nil)
    }

    private static let fullKeys = ["a", "bc", "bl", "br", "bw", "c", "cv", "h", "i", "k", "m", "n", "r", "t", "tl", "tr", "u", "v", "w", "x", "y"]
    private static let compactKeys: [String: [String]] = [
        Kind.image.rawValue: ["a", "h", "i", "k", "m", "n", "r", "u", "v", "w", "x", "y"],
        Kind.rect.rawValue: ["a", "bc", "bw", "c", "cv", "h", "i", "k", "r", "u", "v", "w", "x", "y"],
        Kind.circle.rawValue: ["a", "bc", "bw", "c", "cv", "h", "i", "k", "r", "u", "v", "w", "x", "y"],
        "pollRect": ["a", "c", "cv", "h", "i", "k", "r", "v", "w", "x", "y"],
        "pollBar": ["a", "c", "h", "i", "k", "r", "v", "w", "x", "y"],
        "pollPop": ["a", "h", "i", "k", "n", "v", "w", "x", "y"],
        "pollSpinner": ["c", "h", "i", "k", "w", "x", "y"],
        "pollAvatar": ["a", "h", "i", "k", "n", "v", "w", "x", "y"],
        "pollFrames": ["h", "i", "k", "w", "x", "y"],
        "pollShimmer": ["c", "h", "i", "k", "n", "w", "x", "y"],
        "pollTime": ["c", "h", "i", "k", "w", "x", "y"],
        "pollOption": ["i", "k"]
    ]

    func value(imageName: String?, key: Int) -> Value {
        let corners = self.corners ?? Corners(radius, radius, radius, radius)
        let uneven = !corners.isUniform
        let kindName = custom ?? kind.rawValue
        let keys = !uneven && material == nil ? Self.compactKeys[kindName] ?? Self.fullKeys : Self.fullKeys
        var fields: [String: Value] = [:]
        fields.reserveCapacity(keys.count + extra.count)
        for field in keys {
            switch field {
            case "a": fields[field] = ChatLoomDrawnRecord.number(alpha)
            case "bc": fields[field] = ChatLoomDrawnRecord.color(borderColor ?? .clear)
            case "bl": fields[field] = ChatLoomDrawnRecord.number(corners.bottomLeading)
            case "br": fields[field] = ChatLoomDrawnRecord.number(corners.bottomTrailing)
            case "bw": fields[field] = ChatLoomDrawnRecord.number(borderColor == nil ? 0 : borderWidth)
            case "c": fields[field] = ChatLoomDrawnRecord.color(color ?? .clear)
            case "cv": fields[field] = .bool(continuous && !uneven)
            case "h": fields[field] = ChatLoomDrawnRecord.number(frame.height)
            case "i": fields[field] = .string(id)
            case "k": fields[field] = .string(kindName)
            case "m": fields[field] = .string(mode)
            case "n": fields[field] = .string(imageName ?? (kind == .media ? name.map { ChatLoomDrawnRich.mediaPrefix + "\(key):" + $0 } : name) ?? "")
            case "r": fields[field] = ChatLoomDrawnRecord.number(uneven ? 0 : corners.topLeading)
            case "t": fields[field] = ChatLoomDrawnRecord.color(material)
            case "tl": fields[field] = ChatLoomDrawnRecord.number(corners.topLeading)
            case "tr": fields[field] = ChatLoomDrawnRecord.number(corners.topTrailing)
            case "u": fields[field] = .bool(uneven)
            case "v": fields[field] = .double(animation)
            case "w": fields[field] = ChatLoomDrawnRecord.number(frame.width)
            case "x": fields[field] = ChatLoomDrawnRecord.number(frame.minX)
            case "y": fields[field] = ChatLoomDrawnRecord.number(frame.minY)
            default: break
            }
        }
        fields.merge(extra) { _, added in added }
        if custom == "rtSlide" { fields["row"] = .int(key) }
        return .record(LoomRecord(fields))
    }

    static func layers(_ elements: [ChatLoomDrawnElement], names: ArraySlice<String>, key: Int) -> (under: Value, over: Value) {
        guard case let .list(all) = values(elements, names: names, key: key) else { return (.list([]), .list([])) }
        let pairs = zip(elements, all)
        return (.list(pairs.filter { !$0.0.overlay }.map(\.1)), .list(pairs.filter { $0.0.overlay }.map(\.1)))
    }

    static func values(_ elements: [ChatLoomDrawnElement], names: ArraySlice<String>, key: Int) -> Value {
        var index = names.startIndex
        return .list(elements.map { element in
            var imageName: String?
            if element.image != nil {
                imageName = names[index]
                index += 1
            }
            return element.value(imageName: imageName, key: key)
        })
    }
}

struct ChatLoomDrawnChrome {
    let rowItem: HostedRowItem?
    let rowContext: (any AccountContextProtocol)?
    let width: CGFloat
    let textOffset: CGFloat
    let backdrop: ChatLoomBubbleBackdrop
    let content: CGRect
    let stamp: CGRect
    let time: ChatLoomTextBubble.Text?
    let edit: ChatLoomTextBubble.Text?
    let state: ChatLoomTextBubble.Check?
    let read: ChatLoomTextBubble.Check?
    var fillMode: String
    var families: ChatLoomBubbleFamilies
    var extras = ChatLoomTextBubble.Extras()
    var heads: [ChatLoomDrawnTextSource] = []
    var captions: [ChatLoomDrawnTextSource] = []
    var others: [ChatLoomDrawnTextSource] = []
    var rowChrome: ChatLoomDrawnRowChrome?

    var frame: CGRect { backdrop.frame }

    @inline(__always)
    static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    struct Compact {
        let row: ChatHistoryMessageRow
        let width: CGFloat
        let textOffset: CGFloat
        let mask: (CGImage, NSEdgeInsets)?
        let geometry: ChatCompactCardGeometry
        let date: ChatHostSelectableText?
        let state: CGImage?
        let read: CGImage?
        let family: ChatLoomBubbleFamilies
        var share: ChatLoomDrawnRowChrome.Button? = nil
        var comments: ChatLoomDrawnRowChrome.Comments? = nil
        var listCommentsWidth: CGFloat = 0
        var header: ChatCompactChrome.List.Header? = nil
        var avatar: ChatCompactChrome.FilledAvatar? = nil
        var delivery: ChatCompactChrome.Delivery? = nil
    }

    static func compact(_ input: Compact) -> Self? {
        let row = input.row
        let interaction = row.chatInteraction
        let width = input.width
        guard width.isFinite, width > 0, !interaction.isMemberTagPreview else { return nil }
        let right = input.geometry.rightFrames
        guard input.date == nil || right?.date != nil else { return nil }
        let presentation = row.presentation
        var families = input.family
        let list = row as? any ChatCompactListRow
        var backdrop: ChatLoomBubbleBackdrop
        if let mask = input.mask {
            guard let made = ChatLoomBubbleBackdrop.make(mask: mask.0, insets: mask.1, frame: input.geometry.bubbleFrame,
                                                         incoming: row.isIncoming, presentation: presentation) else { return nil }
            backdrop = made
        } else {
            guard let made = ChatLoomBubbleBackdrop.list(width: width, height: input.geometry.height) else { return nil }
            backdrop = made
        }
        var fillMode = ChatLoomTextBubble.stretchFill
        guard let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: row.isBubbled && !row.isIncoming, interaction: interaction, presentation: presentation) else { return nil }
        backdrop = outgoingFill.apply(backdrop)
        fillMode = outgoingFill.mode
        if outgoingFill.isGradient { families.insert(.gradient) }
        let frame = backdrop.frame
        let stamp = input.geometry.stampFrame.offsetBy(dx: list?.listStampShift ?? 0, dy: 0)
        let timeFrame = right?.date?.offsetBy(dx: stamp.minX, dy: stamp.minY)
        guard valid(frame), timeFrame.map(valid) ?? true else { return nil }
        guard var rowChrome = list.flatMap({ row in row.listChrome?.drawing(row: row, header: input.header, stamp: stamp) })
                ?? ChatLoomDrawnRowChrome.plain(.init(account: row.context.account, shift: 0, stamp: stamp, slots: .init(),
                                                     secret: interaction.peerId.namespace == Namespaces.Peer.SecretChat, clock: nil, failed: nil)) else { return nil }
        input.delivery?.append(to: &rowChrome)
        if let share = input.share {
            rowChrome.share = share
            rowChrome.regions.append((.share, share.frame))
            rowChrome.families.insert(.share)
        }
        if let comments = input.comments {
            if input.mask == nil {
                let height = ChatCompactChrome.Comments.height
                let content = input.geometry.contentFrame
                guard rowChrome.addComments(comments, frame: CGRect(x: content.minX, y: input.geometry.height - 2 - height,
                                                                    width: max(content.width, input.listCommentsWidth + 10), height: height)) else { return nil }
            } else {
                guard rowChrome.addComments(comments, bubble: frame, incoming: row.isIncoming) else { return nil }
            }
        }
        if let avatar = input.avatar {
            guard ChatCompactChrome.addFilledAvatar(avatar, to: &rowChrome) else { return nil }
        }
        families.formUnion(rowChrome.families)
        var time: ChatLoomTextBubble.Text?
        if let date = input.date, let timeFrame {
            time = ChatLoomTextBubble.Text(date, drawingSize: date.layoutSize, origin: timeFrame.origin)
        }
        func check(_ image: CGImage?, at rect: CGRect?) -> ChatLoomTextBubble.Check? {
            guard let image, let rect else { return nil }
            return ChatLoomTextBubble.Check(image: image, frame: rect.offsetBy(dx: stamp.minX, dy: stamp.minY))
        }
        let state = check(input.state, at: right?.state)
        let read = check(input.read, at: right?.read)
        guard [state, read].compactMap({ $0 }).allSatisfy({ valid($0.frame) }) else { return nil }
        var chrome = Self(rowItem: row, rowContext: row.context, width: width, textOffset: input.textOffset, backdrop: backdrop, content: input.geometry.contentFrame, stamp: stamp,
                          time: time, edit: nil, state: state, read: read, fillMode: fillMode, families: families)
        chrome.rowChrome = rowChrome.isEmpty ? nil : rowChrome
        chrome.extras.regions += rowChrome.regions
        if let header = input.header {
            chrome.heads.append(.init(frame: header.frame, layout: header.author, role: .name, selectable: false))
        }
        return chrome
    }

    @discardableResult
    mutating func add(_ suffix: String, _ layout: ChatDrawnSelectableText, at origin: CGPoint, drawingSize: CGSize? = nil,
                      smooth: Bool = false, morph: Bool = false, updatesImmediately: Bool = false) -> CGRect? {
        guard let used = ChatLoomTextBubble.textFamilies(layout) else { return nil }
        let size = drawingSize ?? layout.layoutSize
        let rect = CGRect(origin: origin, size: size)
        guard Self.valid(rect) else { return nil }
        families.formUnion(used)
        extras.parts.append(.init(suffix: suffix, text: .init(layout, drawingSize: size, origin: origin, smooth: smooth),
                                  morph: morph, updatesImmediately: updatesImmediately))
        return rect
    }

    mutating func body(_ layout: ChatDrawnSelectableText, at origin: CGPoint, drawingSize: CGSize? = nil) -> ChatLoomTextBubble.Text? {
        guard let used = ChatLoomTextBubble.textFamilies(layout) else { return nil }
        let size = drawingSize ?? layout.layoutSize
        guard Self.valid(CGRect(origin: origin, size: size)) else { return nil }
        families.formUnion(used)
        return ChatLoomTextBubble.Text(layout, drawingSize: size, origin: origin)
    }

    mutating func mark(_ image: CGImage, frame: CGRect) -> Bool {
        guard Self.valid(frame) else { return false }
        extras.marks.append(ChatLoomTextBubble.Check(image: image, frame: frame))
        return true
    }

    mutating func element(_ element: ChatLoomDrawnElement) -> Bool {
        guard element.valid else { return false }
        extras.rich.append(element)
        return true
    }

    mutating func anchor(_ id: String, _ frame: CGRect) {
        guard Self.valid(frame) else { return }
        extras.anchors.append((id, frame))
    }

    mutating func text(_ layout: ChatDrawnSelectableText, frame: CGRect, role: ChatLoomDrawnTextSource.Role = .other, selectable: Bool = true) {
        guard Self.valid(frame) else { return }
        others.append(ChatLoomDrawnTextSource(frame: frame, layout: layout, role: role, selectable: selectable))
    }

    func bubble(body: ChatLoomTextBubble.Text, bodyRole: ChatLoomDrawnTextSource.Role? = nil, bodySelectable: Bool = true, backdrop: ChatLoomBubbleBackdrop? = nil) -> ChatLoomTextBubble {
        var extras = self.extras
        var texts = heads
        if let bodyRole {
            texts.append(ChatLoomDrawnTextSource(frame: CGRect(origin: body.origin, size: body.drawingSize), layout: body.layout, role: bodyRole, selectable: bodySelectable))
        }
        texts += captions
        texts += others
        var drawn = texts.map(\.drawnText)
        drawn += (rowChrome?.texts ?? []).filter { $0.role != .time }.map { ChatLoomDrawnText(frame: $0.frame, layout: $0.layout, role: .init($0.role), selectable: $0.selectable) }
        if let time {
            drawn.append(ChatLoomDrawnText(frame: stamp, layout: time.layout, role: .time, selectable: false))
        }
        extras.texts = drawn
        return ChatLoomTextBubble(backdrop: backdrop ?? self.backdrop, body: body, time: time, edit: edit, state: state, read: read,
                                  fillMode: fillMode, extras: extras, families: families, chrome: rowChrome)
    }

    static func markupIcon(_ button: ReplyMarkupButtonLayout, node: ReplyMarkupNode) -> CGImage? {
        let theme = button.presentation
        switch button.button.action {
        case let .url(url):
            return !url.isSingleEmoji && !node.loomIsPostSuggest ? theme.chat.chatActionUrl(theme: theme) : nil
        case .payment:
            return node.loomXtr ? nil : theme.chat.chatInvoiceAction(theme: theme)
        case .switchInline:
            return theme.chat.chatActionShare(theme: theme)
        case .openUserProfile:
            return theme.chat.chatActionProfile(theme: theme)
        case .openWebApp, .openWebView:
            return theme.chat.chatActionWebUrl(theme: theme)
        case .copyText:
            return theme.chat.chatActionCopy(theme: theme)
        default:
            return nil
        }
    }
}

enum ChatLoomDrawnRich {
    static let mediaPrefix = "chatrich:"

    static func owns(_ row: HostedRowItem) -> Bool {
        row is ChatCompactCardItem
    }

    static func hostsLayer(_ source: String) -> Bool {
        source.hasPrefix(mediaPrefix) && (source.contains(":wp:live.") || source.contains(":wp:glive.") || source.contains(":wp:video.") || source.contains(":wp:gvideo.") || source.contains(":rt:video."))
    }

    static func hostedLayer(owner: ChatLoomDrawnRows, source: String) -> LoomHostedLayer? {
        guard hostsLayer(source) else { return nil }
        let parts = source.dropFirst(mediaPrefix.count).split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, let key = Int(parts[0]), owner.registration(for: key) != nil else { return nil }
        if parts[1] == "rt" {
            let video = parts[2].split(separator: ".").map(String.init)
            guard video.count == 3, video[0] == "video", let index = Int(video[1]), let item = owner.rowItem?(key) as? any ChatLoomRichDocumentHost else { return nil }
            return ChatLoomDrawnWebpageLiveLayer(richItem: item, index: index, square: video[2] == "1")
        }
        guard parts[1] == "wp", let host = owner.rowItem?(key) as? ChatLoomWebpageHost else { return nil }
        let argument = parts[2].split(separator: ".", maxSplits: 1).map(String.init)
        guard argument.count == 2 else { return nil }
        return ChatLoomDrawnWebpageLiveLayer(kind: argument[0], token: argument[1], item: host)
    }

    static func mediaControl(owner: ChatLoomDrawnRows, source: String, size: NSSize) -> LoomNativeControl? {
        guard source.hasPrefix(mediaPrefix) else { return nil }
        let parts = source.dropFirst(mediaPrefix.count).split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, let key = Int(parts[0]), owner.registration(for: key) != nil, let row = owner.rowItem?(key) else { return nil }
        switch parts[1] {
        case "wp":
            if let host = row as? ChatLoomWebpageHost {
                return ChatLoomDrawnWebpage.mediaControl(argument: parts[2], host: host, size: size)
            }
        case "gw":
            if let row = row as? ChatHistoryMessageRow {
                return ChatLoomDrawnGiveaway.mediaControl(argument: parts[2], item: row, size: size)
            }
        case "rt":
            return ChatLoomDrawnRichText.mediaControl(argument: parts[2], item: row, size: size)
        default:
            break
        }
        return nil
    }
}

final class ChatLoomDrawnRichImages: LoomImageSource {
    static let avatarPrefix = "chatrichavatar:"

    private struct Avatar {
        let peer: Peer
        let font: NSFont
    }

    private final class Load {
        let disposable = MetaDisposable()
        deinit { disposable.dispose() }
    }

    private static var avatars: [String: Avatar] = [:]
    static let avatarLimit = 1024
    private lazy var webpageImages: LoomImagePipeline = {
        let pipeline = fallback as? LoomImagePipeline ?? LoomImagePipeline()
        if !pipeline.handles(ChatLoomDrawnWebpage.imagePrefix) {
            ChatLoomDrawnWebpage.register(pipeline)
        }
        return pipeline
    }()

    private let account: Account
    private let fallback: LoomImageSource?

    init(account: Account, fallback: LoomImageSource?) {
        self.account = account
        self.fallback = fallback
    }

    private func imageSource(for name: String) -> LoomImageSource? {
        name.hasPrefix(ChatLoomDrawnWebpage.imagePrefix) ? webpageImages : fallback
    }

    static func avatar(_ peer: Peer, token: String, font: NSFont) -> String {
        let name = avatarPrefix + token
        if avatars.count >= avatarLimit, avatars[name] == nil { avatars.removeAll(keepingCapacity: true) }
        avatars[name] = Avatar(peer: peer, font: font)
        return name
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.avatarPrefix) || ChatLoomDrawnGeneratedImages.handles(name) || ChatLoomDrawnInvoiceImages.handles(name)
            || imageSource(for: name)?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(Self.avatarPrefix) && !ChatLoomDrawnGeneratedImages.handles(name) && !ChatLoomDrawnInvoiceImages.handles(name)
            && imageSource(for: name)?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if ChatLoomDrawnGeneratedImages.handles(name) { return loadImage(name, size: size, scale: scale, update: update) }
        if ChatLoomDrawnInvoiceImages.handles(name) { return loadImage(name, size: size, scale: scale, update: update) }
        guard !name.hasPrefix(Self.avatarPrefix) else { return loadImage(name, size: size, scale: scale, update: update) }
        guard let source = imageSource(for: name) else { return nil }
        return source.appliesTransforms(name) ? source.loadImage(name, size: size, scale: scale, options: options, update: update)
            : source.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if ChatLoomDrawnGeneratedImages.handles(name) {
            update(ChatLoomDrawnGeneratedImages.image(name), false)
            return nil
        }
        if ChatLoomDrawnInvoiceImages.handles(name) { return ChatLoomDrawnInvoiceImages.load(name, account: account, update: update) }
        guard name.hasPrefix(Self.avatarPrefix) else { return imageSource(for: name)?.loadImage(name, size: size, scale: scale, update: update) }
        guard let avatar = Self.avatars[name] else {
            update(nil, false)
            return nil
        }
        let load = Load()
        load.disposable.set((Self.signal(avatar.peer, account: account, size: size, scale: scale, font: avatar.font) |> deliverOnMainQueue).start(next: { image, animated in
            update(image, animated)
        }))
        return LoomImageRequest { load.disposable.dispose() }
    }

    static func signal(_ peer: Peer, account: Account, size: CGSize, scale: CGFloat, font: NSFont) -> Signal<(CGImage?, Bool), NoError> {
        if let emptyAvatar = peer.emptyAvatar {
            return generateEmptyPhoto(size, type: emptyAvatar, bubble: false) |> map { ($0, false) }
        }
        let isForum = peer.isForumOrMonoForum || peer is TelegramCommunity
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: font, synchronousLoad: false, disableForum: !isForum)
    }
}

extension ChatLoomDrawnRows {
    func anchors(for key: Int) -> [(id: String, frame: CGRect)] {
        registration(for: key)?.anchors ?? []
    }

    func anchor(at point: CGPoint, key: Int) -> String? {
        anchors(for: key).last(where: { $0.frame.contains(point) })?.id
    }
}

enum ChatLoomDrawnGeneratedImages {
    static let prefix = "chatrichimg:"
    static let limit = 512
    private static var images: [String: CGImage] = [:]
    private static var order: [String] = []
    private static var names: [ObjectIdentifier: String] = [:]
    private static var next = 0
    private static let lock = NSLock()

    static func handles(_ name: String) -> Bool {
        name.hasPrefix(prefix)
    }

    static func name(_ image: CGImage) -> String {
        let id = ObjectIdentifier(image)
        lock.lock()
        defer { lock.unlock() }
        if let name = names[id], let stored = images[name], stored === image { return name }
        next += 1
        let name = prefix + String(next)
        images[name] = image
        names[id] = name
        order.append(name)
        if order.count > limit {
            let evicted = order.removeFirst()
            if let old = images.removeValue(forKey: evicted) { names[ObjectIdentifier(old)] = nil }
        }
        return name
    }

    static func image(_ name: String) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        return images[name]
    }

    static func element(_ id: String, _ image: CGImage, _ frame: CGRect, mode: String = "stretch") -> ChatLoomDrawnElement {
        ChatLoomDrawnElement.source(id, name(image), frame, mode: mode)
    }
}

struct ChatLoomDrawnTextSource {
    enum Role {
        case body
        case caption
        case name
        case forward
        case badge
        case time
        case other
    }

    let frame: CGRect
    let layout: ChatDrawnSelectableText
    let role: Role
    let selectable: Bool
}

extension ChatLoomDrawnTextSource {
    var drawnText: ChatLoomDrawnText {
        let mapped: ChatLoomDrawnText.Role
        switch role {
        case .body: mapped = .body
        case .caption: mapped = .caption
        case .name: mapped = .name
        case .forward: mapped = .forward
        case .badge: mapped = .badge
        case .time: mapped = .time
        case .other: mapped = .other
        }
        return ChatLoomDrawnText(frame: frame, layout: layout, role: mapped, selectable: selectable)
    }
}
