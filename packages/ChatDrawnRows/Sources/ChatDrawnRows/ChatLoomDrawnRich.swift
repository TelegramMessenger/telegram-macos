import Foundation; import PlatformServices; import LoomAppKit
import InputTextView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import Colors; import FoundationUtils

extension ChatLoomBubbleFamilies {
    public static let markup = ChatLoomBubbleFamilies(rawValue: 1 << 40)
    public static let webpage = ChatLoomBubbleFamilies(rawValue: 1 << 41)
    public static let contact = ChatLoomBubbleFamilies(rawValue: 1 << 42)
    public static let invoice = ChatLoomBubbleFamilies(rawValue: 1 << 43)
    public static let giveaway = ChatLoomBubbleFamilies(rawValue: 1 << 44)
    public static let poll = ChatLoomBubbleFamilies(rawValue: 1 << 45)
    public static let todo = ChatLoomBubbleFamilies(rawValue: 1 << 46)
    public static let richDocument = ChatLoomBubbleFamilies(rawValue: 1 << 47)
    public static let captions = ChatLoomBubbleFamilies(rawValue: 1 << 48)
    public static let rich: ChatLoomBubbleFamilies = [.markup, .webpage, .contact, .invoice, .giveaway, .poll, .todo, .richDocument, .captions]

    public static let richNames: [(String, ChatLoomBubbleFamilies)] = [
        ("markup", .markup), ("webpage", .webpage), ("contact", .contact), ("invoice", .invoice), ("giveaway", .giveaway),
        ("poll", .poll), ("todo", .todo), ("richdoc", .richDocument), ("captions", .captions), ("rich", .rich)
    ]
}

public struct ChatLoomDrawnElement {
    public enum Kind: String {
        case rect = "r"
        case circle = "c"
        case image = "i"
        case media = "m"
    }

    public struct Corners: Equatable {
        public var topLeading: CGFloat
        public var topTrailing: CGFloat
        public var bottomLeading: CGFloat
        public var bottomTrailing: CGFloat

        public init(_ topLeading: CGFloat, _ topTrailing: CGFloat, _ bottomLeading: CGFloat, _ bottomTrailing: CGFloat) {
            self.topLeading = topLeading
            self.topTrailing = topTrailing
            self.bottomLeading = bottomLeading
            self.bottomTrailing = bottomTrailing
        }

        public var isUniform: Bool {
            topLeading == topTrailing && topLeading == bottomLeading && topLeading == bottomTrailing
        }
    }

    public var kind: Kind
    public var id: String
    public var frame: CGRect
    public var color: PlatformColor?
    public var radius: CGFloat = 0
    public var corners: Corners?
    public var continuous = true
    public var borderColor: PlatformColor?
    public var borderWidth: CGFloat = 0
    public var image: LoomPixelImage?
    var webpageLabel: ChatLoomDrawnWebpage.Label?
    public var name: String?
    public var mode = "stretch"
    public var alpha: CGFloat = 1
    public var material: PlatformColor?
    public var animation: Double = 0
    public var custom: String?
    public var extra: [String: Value] = [:]
    public var overlay = false

    public static func rect(_ id: String, _ frame: CGRect, color: PlatformColor, radius: CGFloat = 0) -> Self {
        Self(kind: .rect, id: id, frame: frame, color: color, radius: radius)
    }

    public static func circle(_ id: String, _ frame: CGRect, color: PlatformColor?, border: PlatformColor? = nil, width: CGFloat = 0) -> Self {
        Self(kind: .circle, id: id, frame: frame, color: color, borderColor: border, borderWidth: width)
    }

    public static func source(_ id: String, _ name: String, _ frame: CGRect, radius: CGFloat = 0, mode: String = "fill") -> Self {
        Self(kind: .image, id: id, frame: frame, radius: radius, name: name, mode: mode)
    }

    public static func source(_ id: String, _ label: ChatLoomDrawnWebpage.Label, _ frame: CGRect, mode _: String) -> Self {
        var element = Self.rect(id, frame, color: label.duration ? PlatformColor(0x000000, 0.8) : .clear,
                                radius: label.duration ? ChatLoomDrawnWebpage.durationRadius : 0)
        element.continuous = false
        element.webpageLabel = label
        return element
    }

    public static func barBox(_ id: String, _ frame: CGRect, color: PlatformColor, radius: CGFloat, bar: ChatLoomReplyBar?) -> Self {
        var element = Self(kind: .rect, id: id, frame: frame, color: color, radius: radius)
        element.custom = "rb"
        element.extra = ["bar": bar?.value ?? .null]
        return element
    }

    public static func media(_ id: String, kind: String, argument: String, _ frame: CGRect) -> Self {
        Self(kind: .media, id: id, frame: frame, name: "\(kind):\(argument)")
    }

    public var images: [LoomPixelImage] {
        image.map { [$0] } ?? []
    }

    public var valid: Bool {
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

    public func value(imageName: String?, key: Int) -> Value {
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

    public static func layers(_ elements: [ChatLoomDrawnElement], names: ArraySlice<String>, key: Int) -> (under: Value, over: Value) {
        guard case let .list(all) = values(elements, names: names, key: key) else { return (.list([]), .list([])) }
        let pairs = zip(elements, all)
        return (.list(pairs.filter { !$0.0.overlay }.map(\.1)), .list(pairs.filter { $0.0.overlay }.map(\.1)))
    }

    public static func values(_ elements: [ChatLoomDrawnElement], names: ArraySlice<String>, key: Int) -> Value {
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

public struct ChatLoomDrawnChrome {
    public let rowItem: HostedRowItem?
    public let rowContext: (any AccountContextProtocol)?
    public let backdrop: ChatLoomBubbleBackdrop
    public let content: CGRect
    public let stamp: CGRect
    public let time: ChatLoomTextBubble.Text?
    public let edit: ChatLoomTextBubble.Text?
    public let state: ChatLoomTextBubble.Check?
    public let read: ChatLoomTextBubble.Check?
    public var fillMode: String
    public var families: ChatLoomBubbleFamilies
    public var extras = ChatLoomTextBubble.Extras()
    public var heads: [ChatLoomDrawnTextSource] = []
    public var captions: [ChatLoomDrawnTextSource] = []
    public var others: [ChatLoomDrawnTextSource] = []
    public var rowChrome: ChatLoomDrawnRowChrome?

    public var frame: CGRect { backdrop.frame }

    @inline(__always)
    public static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    @discardableResult
    public mutating func add(_ suffix: String, _ layout: ChatDrawnSelectableText, at origin: CGPoint, drawingSize: CGSize? = nil,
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

    public mutating func body(_ layout: ChatDrawnSelectableText, at origin: CGPoint, drawingSize: CGSize? = nil) -> ChatLoomTextBubble.Text? {
        guard let used = ChatLoomTextBubble.textFamilies(layout) else { return nil }
        let size = drawingSize ?? layout.layoutSize
        guard Self.valid(CGRect(origin: origin, size: size)) else { return nil }
        families.formUnion(used)
        return ChatLoomTextBubble.Text(layout, drawingSize: size, origin: origin)
    }

    public mutating func mark(_ image: LoomPixelImage, frame: CGRect) -> Bool {
        guard Self.valid(frame) else { return false }
        extras.marks.append(ChatLoomTextBubble.Check(image: image, frame: frame))
        return true
    }

    public mutating func element(_ element: ChatLoomDrawnElement) -> Bool {
        guard element.valid else { return false }
        if let label = element.webpageLabel {
            let frame = element.frame
            let origin = label.duration ? frame.focus(label.text.layoutSize).offsetBy(dx: frame.minX, dy: frame.minY).origin : frame.origin
            guard add(element.id, label.text, at: origin) != nil else { return false }
            if label.duration {
                var background = element
                background.webpageLabel = nil
                extras.rich.append(background)
            }
            return true
        }
        extras.rich.append(element)
        return true
    }

    public mutating func anchor(_ id: String, _ frame: CGRect) {
        guard Self.valid(frame) else { return }
        extras.anchors.append((id, frame))
    }

    public mutating func text(_ layout: ChatDrawnSelectableText, frame: CGRect, role: ChatLoomDrawnTextSource.Role = .other, selectable: Bool = true) {
        guard Self.valid(frame) else { return }
        others.append(ChatLoomDrawnTextSource(frame: frame, layout: layout, role: role, selectable: selectable))
    }

    public func bubble(body: ChatLoomTextBubble.Text, bodyRole: ChatLoomDrawnTextSource.Role? = nil, bodySelectable: Bool = true, backdrop: ChatLoomBubbleBackdrop? = nil) -> ChatLoomTextBubble {
        var extras = self.extras
        var texts = heads
        if let bodyRole {
            texts.append(ChatLoomDrawnTextSource(frame: CGRect(origin: body.origin, size: body.drawingSize), layout: body.layout, role: bodyRole, selectable: bodySelectable))
        }
        texts += captions
        texts += others
        texts += (rowChrome?.texts ?? []).filter { $0.role != .time }
        if let time {
            texts.append(ChatLoomDrawnText(frame: stamp, layout: time.layout, role: .time, selectable: false))
        }
        extras.texts = texts
        return ChatLoomTextBubble(backdrop: backdrop ?? self.backdrop, body: body, time: time, edit: edit, state: state, read: read,
                                  fillMode: fillMode, extras: extras, families: families, chrome: rowChrome)
    }

    public init(
        rowItem: HostedRowItem?,
        rowContext: (any AccountContextProtocol)?,
        width _: CGFloat,
        textOffset _: CGFloat,
        backdrop: ChatLoomBubbleBackdrop,
        content: CGRect,
        stamp: CGRect,
        time: ChatLoomTextBubble.Text?,
        edit: ChatLoomTextBubble.Text?,
        state: ChatLoomTextBubble.Check?,
        read: ChatLoomTextBubble.Check?,
        fillMode: String,
        families: ChatLoomBubbleFamilies
    ) {
        self.rowItem = rowItem
        self.rowContext = rowContext
        self.backdrop = backdrop
        self.content = content
        self.stamp = stamp
        self.time = time
        self.edit = edit
        self.state = state
        self.read = read
        self.fillMode = fillMode
        self.families = families
    }
}

enum ChatLoomDrawnRich {
    static let mediaPrefix = "chatrich:"

    static func hostsLayer(_ source: String) -> Bool {
        source.hasPrefix(mediaPrefix) && hostedKinds.contains { source.contains($0) }
    }

    static let webpageStickerKinds = ["sticker", "tile", "prize", "gsticker"]
    private static let hostedKinds = (["live", "glive", "video", "gvideo", "round", "emoji"] + webpageStickerKinds).map { ":wp:\($0)." }
        + [":rt:video.", ":rt:sticker.", ":gw:"]

    static func webpageStickerLayer(argument: String, host: ChatLoomWebpageHost) -> LoomHostedLayer? {
        guard let kind = argument.split(separator: ".", maxSplits: 1).first, webpageStickerKinds.contains(String(kind)) else { return nil }
        return ChatLoomDrawnFileStickerLayer { [weak host] in
            host.flatMap { ChatDrawnRowsHooks.shared.webpageStickerFile(argument, $0) }
        }
    }

    static func richStickerLayer(argument: String, item: any ChatDrawnRichDocumentRow) -> LoomHostedLayer? {
        let parts = argument.split(separator: ".").map(String.init)
        guard parts.count == 2, parts[0] == "sticker", let index = Int(parts[1]) else { return nil }
        return ChatLoomDrawnFileStickerLayer { [weak item] in
            guard let item, let file = item.richMedia(index)?.media as? TelegramMediaFile else { return nil }
            return (file, item.context)
        }
    }

    static func hostedLayer(owner: ChatLoomDrawnRows, source: String) -> LoomHostedLayer? {
        guard hostsLayer(source), let (key, kind, value) = parse(source, owner: owner) else { return nil }
        if kind == "gw" { return ChatLoomDrawnGiveaway.hostedLayer(argument: value) }
        if kind == "rt" {
            guard let item = owner.rowItem?(key) as? any ChatDrawnRichDocumentRow else { return nil }
            if let sticker = richStickerLayer(argument: value, item: item) { return sticker }
            let video = value.split(separator: ".").map(String.init)
            guard video.count == 3, video[0] == "video", let index = Int(video[1]) else { return nil }
            return ChatLoomDrawnWebpageLiveLayer(richItem: item, index: index, square: video[2] == "1", round: video[2] == "2")
        }
        guard kind == "wp", let host = owner.rowItem?(key) as? ChatLoomWebpageHost else { return nil }
        if let sticker = webpageStickerLayer(argument: value, host: host) { return sticker }
        let argument = value.split(separator: ".", maxSplits: 1).map(String.init)
        guard argument.count == 2 else { return nil }
        if argument[0] == "emoji" {
            guard let context = host.webpageLayout?.context,
                  let suffix = argument[1].split(separator: "~").last, let id = Int64(suffix) else { return nil }
            return ChatLoomDrawnWebpageEmojiLayer(fileId: id, context: context)
        }
        return ChatLoomDrawnWebpageLiveLayer(kind: argument[0], token: argument[1], item: host)
    }

    private static func parse(_ source: String, owner: ChatLoomDrawnRows) -> (key: Int, kind: String, value: String)? {
        let parts = source.dropFirst(mediaPrefix.count).split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, let key = Int(parts[0]), owner.registration(for: key) != nil else { return nil }
        return (key, parts[1], parts[2])
    }

    static func mediaControl(owner: ChatLoomDrawnRows, source: String, size: NSSize) -> LoomNativeControl? {
        guard source.hasPrefix(mediaPrefix), let (key, kind, value) = parse(source, owner: owner), let row = owner.rowItem?(key) else { return nil }
        switch kind {
        case "wp":
            if let host = row as? ChatLoomWebpageHost {
                return ChatDrawnRowsHooks.shared.webpageMediaControl(value, host, size)
            }
        case "rt":
            return ChatDrawnRowsHooks.shared.richTextMediaControl(value, row, size)
        default:
            break
        }
        return nil
    }
}

public final class ChatLoomDrawnRichImages: LoomImageSource {
    public static let avatarPrefix = "chatrichavatar:"

    private struct Avatar {
        let peer: Peer
        let font: LoomFont
    }

    private static var avatars: [String: Avatar] = [:]
    public static let avatarLimit = 1024
    private lazy var webpageImages: LoomImagePipeline = {
        let pipeline = fallback as? LoomImagePipeline ?? LoomImagePipeline()
        if !pipeline.handles(ChatLoomDrawnWebpage.imagePrefix) {
            ChatLoomDrawnWebpage.register(pipeline)
        }
        return pipeline
    }()

    private let account: Account
    private let fallback: LoomImageSource?

    public init(account: Account, fallback: LoomImageSource?) {
        self.account = account
        self.fallback = fallback
    }

    private func imageSource(for name: String) -> LoomImageSource? {
        name.hasPrefix(ChatLoomDrawnWebpage.imagePrefix) ? webpageImages : fallback
    }

    public static func avatar(_ peer: Peer, token: String, font: LoomFont) -> String {
        let name = avatarPrefix + token
        if avatars.count >= avatarLimit, avatars[name] == nil { avatars.removeAll(keepingCapacity: true) }
        avatars[name] = Avatar(peer: peer, font: font)
        return name
    }

    public static func token(_ prefix: String, _ message: Message, _ peer: Peer) -> String {
        let photo = peer.smallProfileImage?.resource.id.stringRepresentation ?? ""
        return "\(prefix)_\(ChatLoomDrawnWebpage.messageToken(message))_\(peer.id.toInt64())_\(photo)"
    }

    public func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.avatarPrefix) || ChatLoomDrawnGeneratedImages.handles(name) || ChatLoomDrawnInvoiceImages.handles(name)
            || imageSource(for: name)?.handles(name) == true
    }

    public func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(Self.avatarPrefix) && !ChatLoomDrawnGeneratedImages.handles(name) && !ChatLoomDrawnInvoiceImages.handles(name)
            && imageSource(for: name)?.appliesTransforms(name) == true
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if ChatLoomDrawnGeneratedImages.handles(name) || ChatLoomDrawnInvoiceImages.handles(name) || name.hasPrefix(Self.avatarPrefix) {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        guard let source = imageSource(for: name) else { return nil }
        return source.appliesTransforms(name) ? source.loadImage(name, size: size, scale: scale, options: options, update: update)
            : source.loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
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
        let load = ChatLoomDrawnRichFetch()
        load.disposable.set((Self.signal(avatar.peer, account: account, size: size, scale: scale, font: avatar.font) |> deliverOnMainQueue).start(next: { image, animated in
            update(image, animated)
        }))
        return LoomImageRequest { load.disposable.dispose() }
    }

    public static func signal(_ peer: Peer, message: Message? = nil, account: Account, size: CGSize, scale: CGFloat,
                              font: LoomFont) -> Signal<(LoomPixelImage?, Bool), NoError> {
        if let emptyAvatar = peer.emptyAvatar {
            return .single((renderEmptyPhoto(size, type: emptyAvatar, bubble: false), false))
        }
        let isForum = peer.isForumOrMonoForum || peer is TelegramCommunity
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), message, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: font, synchronousLoad: false, disableForum: !isForum)
    }
}

public enum ChatLoomDrawnGeneratedImages {
    public static let prefix = "chatrichimg:"
    public static let limit = 512
    private static var images: [String: LoomPixelImage] = [:]
    private static var order: [String] = []
    private static var names: [ObjectIdentifier: String] = [:]
    private static var next = 0
    private static let lock = NSLock()

    public static func handles(_ name: String) -> Bool {
        name.hasPrefix(prefix)
    }

    public static func name(_ image: LoomPixelImage) -> String {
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

    public static func image(_ name: String) -> LoomPixelImage? {
        lock.lock()
        defer { lock.unlock() }
        return images[name]
    }

    public static func element(_ id: String, _ image: LoomPixelImage, _ frame: CGRect, mode: String = "stretch") -> ChatLoomDrawnElement {
        ChatLoomDrawnElement.source(id, name(image), frame, mode: mode)
    }
}

public typealias ChatLoomDrawnTextSource = ChatLoomDrawnText
