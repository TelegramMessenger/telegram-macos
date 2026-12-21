import Cocoa
import ChatCore
import InlineStickerLayer
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaPlayer
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomAppKit; import Colors; import FoundationUtils
import InputView

extension ChatLoomBubbleFamilies {
    public static let service = ChatLoomBubbleFamilies(rawValue: 1 << 11)
}

public struct ChatLoomDrawnService {
    public enum Kind: String {
        case date
        case unread
        case comments
        case replies
        case topic
        case service
        case userInfo
        case newThread
    }

    public enum Region: Equatable {
        case datePill
        case text
        case photo
        case topic
        case commonGroups
        case logAvatar
        case updateApp
    }

    public enum Asset: String {
        case photo
        case topicAvatar
        case topicIcon
        case logAvatar
    }

    public indirect enum Layer {
        case fill(CGRect, NSColor, radius: CGFloat)
        case component(String, CGRect, Value)
        case separatorLine(CGRect, NSColor)
        case text(String, ChatDrawnSelectableText, CGPoint)
        case preparedText(String, LoomHostTextLayout, CGPoint)
        case asset(Asset, CGRect)
        case walletTransfer(CGRect)
        case reactions(CGRect)
        case clip(CGRect, radius: CGFloat, [Layer], press: CGFloat, key: String)
    }

    public static let sourcePrefix = "chatservice:"
    private static let topicEmojiPrefix = "chatservice-topic-icon:"

    public let kind: Kind
    public var layers: [Layer] = []
    public var headerPlan: Value?
    public var documentLayers: Value?
    public var accessibilityLabel: String?
    public var regions: [(region: Region, frame: CGRect)] = []
    public var families: ChatLoomBubbleFamilies = [.service]
    public var requiresEnabledFamilies = true

    private static let layerShape = LoomShape.of(sorted: ["ap", "c", "h", "k", "ls", "ps", "r", "s", "t", "w", "x", "y"])
    private static let rowShape = LoomShape.of(sorted: ["kind", "label", "layers", "svc"])

    public static func unread(_ item: ChatLoomUnreadRowItem, width: CGFloat, height: CGFloat) -> Self? {
        let colors = item.presentation.colors
        guard let layers = item.layers(width: width, height: height, fill: ChatLoomTextBubble.color(colors.grayBackground),
                                       ink: ChatLoomTextBubble.color(colors.grayText)) else { return nil }
        var result = Self(kind: .unread, families: [])
        result.accessibilityLabel = item.text
        result.documentLayers = layers
        return result
    }

    public static func header(_ item: ChatLoomHistoryHeaderItem, width: CGFloat) -> Self {
        var result = Self(kind: Kind(rawValue: item.kind.rawValue)!, families: [])
        var plan = item.layout(at: width)
        let theme = item.chatTheme
        plan["ink"] = .string(ChatLoomTextBubble.color(theme.chatServiceItemTextColor))
        plan["fill"] = .string(ChatLoomTextBubble.color(theme.chatServiceItemColor))
        plan["background"] = .string(ChatLoomTextBubble.color(theme.colors.background))
        plan["foreground"] = .string(ChatLoomTextBubble.color(theme.colors.text))
        plan["serviceBlur"] = .bool(theme.shouldBlurService)
        plan["lite"] = .bool(item.liteBlur)
        plan["interactionLite"] = .bool(item.interactionLiteBlur)
        plan["tint"] = .string(ChatLoomTextBubble.color(theme.blurServiceColor))
        result.headerPlan = .record(plan)
        return result
    }

    public struct TopicFrames: Equatable {
        public let style: String
        public let material: String
        public let background: CGRect
        public let animation: CGRect
        public let text: CGPoint
        public let chevron: CGRect
        public let line: CGRect
    }

    public static func topicFrames(textSize: CGSize, chevronSize: CGSize? = nil, width: CGFloat, height: CGFloat, isTopic: Bool,
                                   vertical: Bool, appearance: [String: Value] = [:]) -> TopicFrames? {
        var row = appearance
        row["w"] = .double(width)
        row["h"] = .double(height)
        row["text"] = ChatLoomDrawnSeparatorLayout.size(textSize)
        row["chevron"] = chevronSize.map(ChatLoomDrawnSeparatorLayout.size)
        row["topic"] = .bool(isTopic)
        row["vertical"] = .bool(vertical)
        let layout = ChatLoomDrawnSeparatorLayout.plan("topic", row: row, metrics: topicMetrics)
        guard let background = ChatLoomDrawnSeparatorLayout.frame(layout?["background"]), ChatLoomDrawnRecord.validRect(background),
              let animation = ChatLoomDrawnSeparatorLayout.frame(layout?["icon"]), ChatLoomDrawnRecord.validRect(animation),
              let chevron = ChatLoomDrawnSeparatorLayout.frame(layout?["chevron"]), ChatLoomDrawnRecord.validRect(chevron),
              let text = ChatLoomDrawnSeparatorLayout.point(layout?["text"]),
              let style = layout?["style"]?.asString, let material = layout?["material"]?.asString,
              let line = ChatLoomDrawnSeparatorLayout.frame(layout?["line"]) else { return nil }
        return TopicFrames(style: style, material: material, background: background, animation: animation, text: text, chevron: chevron, line: line)
    }

    public static var topicMetrics: [String: Value] {
        let metrics = ChatHistoryMetrics.current
        return [
            "forumHeight": .double(metrics.forumTopicPillHeight), "peerHeight": .double(metrics.peerTopicPillHeight),
            "iconSize": .double(metrics.topicIconSize), "iconOffset": .double(metrics.topicIconOffset),
            "titleGap": .double(metrics.topicTitleGap), "chevronGap": .double(metrics.topicChevronGap), "chevronRise": .double(metrics.topicChevronRise),
            "lineHeight": .double(metrics.topicLineHeight), "verticalOffset": .double(metrics.serviceVerticalTopicOffset)
        ].merging(ChatLoomDrawnSeparatorLayout.column) { current, _ in current }
    }

    public static func interactiveText(_ item: any ChatHistoryMessageRow) -> Bool {
        guard let action = item.message?.extendedMedia as? TelegramMediaAction,
              case let .messageAutoremoveTimeoutUpdated(timeout, _) = action.action, let peer = item.chatInteraction.peer else { return false }
        return peer.canManageDestructTimer && timeout > 0
    }

    static func hostLayout(_ text: ChatDrawnSelectableText, paletteIdentity: Int, links: [(range: NSRange, target: String)]) -> LoomHostTextLayout? {
        switch ChatDrawnTextKind(text) {
        case let .label(label):
            return ChatLoomPreparedText(label).hostLayout(drawsEmoji: false)?.withLinks(links, paletteIdentity: paletteIdentity)
        case let .hosted(hosted):
            return selectableHostLayout(hosted.host, value: hosted.value, links: links, palette: paletteIdentity)
        }
    }

    private static let linkedKeys = ChatLoomTextBubble.AttributeKeys.links.union([TextInputAttributes.embedded.rawValue, TextInputAttributes.customEmoji.rawValue])
    private static let plainValuedKeys = ChatLoomTextBubble.AttributeKeys.base.union(linkedKeys).union([
        TextInputAttributes.bold, TextInputAttributes.italic, TextInputAttributes.monospace, TextInputAttributes.strikethrough,
        TextInputAttributes.underline, TextInputAttributes.spoiler, TextInputAttributes.code, .strikethroughStyle, .underlineStyle,
        .kern, .baselineOffset, .backgroundColor
    ].map(\.rawValue))

    public static func selectableHostLayout(_ host: LoomHostTextLayout, value: ChatTextValue, links: [(range: NSRange, target: String)], palette: Int) -> LoomHostTextLayout? {
        guard !links.isEmpty else { return host.withPaletteIdentity(palette) }
        guard value.markKeys.isSubset(of: plainValuedKeys) else { return nil }
        return LoomHostTextLayout(lines: host.lines, origins: host.origins, size: host.size, lineHeight: host.lineHeight, string: value.string, paletteIdentity: palette,
                                  supported: true, links: links, vouchedKeys: linkedKeys, emojis: host.emojis)
    }

    public func admit(key: Int, prefix: String, palette: Int, owner: ChatLoomDrawnRows,
               remainingEntries: Int, remainingCost: Int) -> ChatLoomTextBubble.Admission {
        let registry = owner.registry
        var links: [String: ChatLoomTextBubble.Link] = [:]
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        var texts: [ChatLoomDrawnText] = []
        func collect(_ layers: [Layer], at origin: CGPoint) -> Bool {
            for layer in layers {
                switch layer {
                case let .text(suffix, text, point):
                    let id = "\(prefix).\(suffix)"
                    let table = ChatLoomTextBubble.links(text, prefix: id)
                    guard let layout = Self.hostLayout(text, paletteIdentity: palette, links: table.ranges) else { return false }
                    links.merge(table.values) { current, _ in current }
                    batch.append((id, layout))
                    let frame = CGRect(origin: point, size: text.layoutSize).offsetBy(dx: origin.x, dy: origin.y)
                    texts.append(ChatLoomDrawnText(frame: frame, layout: text, role: suffix == "s" ? .body : .other, selectable: false))
                case let .preparedText(suffix, layout, _):
                    batch.append(("\(prefix).\(suffix)", layout.withPaletteIdentity(palette)))
                case let .clip(rect, _, children, _, _):
                    guard collect(children, at: CGPoint(x: origin.x + rect.minX, y: origin.y + rect.minY)) else { return false }
                default: break
                }
            }
            return true
        }
        guard collect(layers, at: .zero) else { return .unsupported }
        return ChatLoomAdmittedTexts.withAdmission(batch, in: registry, remainingEntries: remainingEntries,
                                                    remainingCost: remainingCost) { admitted in
            let cost = admitted.cost

            guard let spans = admitted.makeSpans() else { return .generationRejected }
            var counters: [String: Int] = [:]
            func layer(_ type: String, _ rect: CGRect, color: Value = .null, radius: CGFloat = 0, source: Value = .null,
                       children: Value = .null, press: CGFloat = 0, key: String? = nil) -> Value {
                let k = key ?? "\(type).\(counters[type, default: 0])"
                counters[type, default: 0] += 1
                return .record(LoomRecord(shape: Self.layerShape, values: [
                    .bool(false), color,
                    ChatLoomDrawnRecord.number(rect.height), .string(k), children,
                    ChatLoomDrawnRecord.number(press), ChatLoomDrawnRecord.number(radius),
                    source, .string(type), ChatLoomDrawnRecord.number(rect.width),
                    ChatLoomDrawnRecord.number(rect.minX), ChatLoomDrawnRecord.number(rect.minY)
                ]))
            }
            var textIndex = 0
            func convert(_ layers: [Layer]) -> [Value]? {
                var values: [Value] = []
                for item in layers {
                    switch item {
                    case let .fill(rect, color, radius):
                        values.append(layer("fill", rect, color: .string(ChatLoomTextBubble.color(color)), radius: radius))
                    case let .component(type, rect, facts):
                        values.append(layer(type, rect, source: facts))
                    case let .separatorLine(rect, color):
                        values.append(layer("separatorLine", rect, color: ChatLoomDrawnRecord.color(color)))
                    case let .text(suffix, _, origin), let .preparedText(suffix, _, origin):
                        guard textIndex < spans.count else { return nil }
                        values.append(layer("text", CGRect(origin: origin, size: .zero), source: spans[textIndex], key: "text.\(suffix)"))
                        textIndex += 1
                    case let .asset(asset, rect):
                        let item = owner.rowItem?(key)
                        let id = "asset.\(asset.rawValue)"
                        if asset == .topicIcon, let row = item as? any ChatDrawnTopicSeparatorRow {
                            let source = Self.topicIconSource(row, key: key, color: row.drawnTopicColor, assets: owner.serviceAssets)
                            values.append(layer("topicIcon", rect, source: source, key: id))
                        } else {
                            let name = ChatLoomDrawnServiceAssets.name(asset, key: key, item: item)
                            values.append(layer("asset", rect, radius: asset == .photo ? rect.width / 2 : 0, source: .string(name), key: id))
                        }
                    case let .walletTransfer(rect):
                        values.append(layer("walletTransfer", rect, source: .string("\(Self.sourcePrefix)\(key):walletTransfer")))
                    case .reactions:
                        break
                    case let .clip(rect, radius, children, press, clipKey):
                        guard let nested = convert(children) else { return nil }
                        values.append(layer("clip", rect, radius: radius, children: .list(nested), press: press, key: "clip.\(clipKey)"))
                    }
                }
                return values
            }
            guard let values = convert(layers) else { return .imagesRejected }
            var row = LoomRecord(shape: Self.rowShape, values: [.string(kind.rawValue), accessibilityLabel.map(Value.string) ?? .null, documentLayers ?? .list(values), .bool(true)])
            if let headerPlan { row["header"] = headerPlan }
            let value = Value.record(row)
            let registrations = admitted.registrations
            var registered = ChatLoomTextBubble.Registered(value: value, registrations: registrations,
                                                           cost: cost, links: links, regions: layers.compactMap {
                                                               guard case let .reactions(rect) = $0 else { return nil }
                                                               return (.reactions, rect)
                                                           }, families: families)
            registered.texts = texts
            ChatDrawnRowsHooks.shared.setServiceRegions(owner, key, regions)
            return .registered(registered)
        }
    }

    public init(kind: Kind, families: ChatLoomBubbleFamilies = [.service], requiresEnabledFamilies: Bool = true) {
        self.kind = kind
        self.families = families
        self.requiresEnabledFamilies = requiresEnabledFamilies
    }
}

extension ChatLoomDrawnRows {
    public func acceptsService(_ row: ChatLoomDrawnService) -> Bool {
        (!row.requiresEnabledFamilies || families.isSuperset(of: row.families)) && (!row.families.contains(.reactions) || rowItem != nil)
    }
}

extension ChatLoomDrawnService {
    static func hostsTopicEmoji(_ source: String) -> Bool {
        source.hasPrefix(topicEmojiPrefix)
    }

    public static func topicIconSource(_ row: any ChatDrawnTopicSeparatorRow, key: Int, color: NSColor, assets: ChatLoomDrawnServiceAssets?) -> Value {
        let image = ChatLoomDrawnServiceAssets.name(.topicIcon, key: key, item: row, topicColor: color)
        let file = ChatLoomDrawnServiceAssets.topic(row)?.info.icon
        let template = file.flatMap { assets?.animatedTemplate($0) }
        return .record([
            "image": .string(image),
            "media": file.map { .string("\(topicEmojiPrefix)\(key):\($0):\(color.argb)") } ?? .null,
            "animated": .bool(template != nil),
            "template": .bool(template == true)
        ])
    }

    static func hostedTopicEmoji(owner: ChatLoomDrawnRows, source: String, size: CGSize) -> LoomHostedLayer? {
        guard hostsTopicEmoji(source),
              let key = source.dropFirst(topicEmojiPrefix.count).split(separator: ":").first.flatMap({ Int($0) }),
              owner.registration(for: key)?.families.contains(.service) == true,
              let row = owner.rowItem?(key) as? any ChatDrawnTopicSeparatorRow else { return nil }
        return hostedTopicEmoji(row: row, source: source, size: size, tint: row.drawnTopicColor)
    }

    public static func hostedTopicEmoji(row: any ChatDrawnTopicSeparatorRow, source: String, size: CGSize, tint: NSColor) -> LoomHostedLayer? {
        guard hostsTopicEmoji(source), size.width > 0, size.height > 0 else { return nil }
        let parts = source.dropFirst(topicEmojiPrefix.count).split(separator: ":")
        guard parts.count == 4, let fileId = Int64(parts[1]),
              ChatLoomDrawnServiceAssets.topic(row)?.info.icon == fileId,
              let context = row.drawnTopicContext else { return nil }
        return ChatLoomTopicEmojiLayer(context: context, fileId: fileId, size: size, tint: parts[3] == "template" ? tint : nil)
    }
}

private final class ChatLoomTopicEmojiLayer: LoomHostedLayer {
    private let sticker: InlineStickerItemLayer

    init(context: any AccountContextProtocol, fileId: Int64, size: CGSize, tint: NSColor?) {
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                         emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: .framesCount(1),
                                         getColors: { file in
            guard let tint, file.isCustomTemplateEmoji else { return [] }
            return [.init(keyPath: "", color: tint)]
        })
        sticker.isPlayable = false
    }

    var layer: CALayer { sticker }
    var playsMedia: Bool { true }

    func hosted(in view: NSView?) {
        sticker.superview = view
    }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}

public final class ChatLoomDrawnServiceAssets: LoomImageSource {
    private static let prefix = "chatserviceimage:"
    private static let applicationIconName = "app.icon"
    private let rowForKey: (Int) -> HostedRowItem?
    private let topicColor: ((any ChatDrawnTopicSeparatorRow) -> NSColor)?
    private let topicChanged: (HostedRowItem) -> Void
    private let fallback: LoomImageSource?
    private var animatedTopics: [Int64: Bool] = [:]
    private lazy var photos = LoomMediaImages(itemForKey: { [weak self] key in
        guard let row = self?.row(key) as? any ChatDrawnEventLogServiceRow, let image = row.drawnEventLogImage else { return nil }
        return LoomMediaImages.Item(media: image, dimensions: nil, signal: { [weak row] scale in row?.drawnEventLogPhotoSignal(scale: scale) ?? .complete() })
    })

    public convenience init(owner: ChatLoomDrawnRows, fallback: LoomImageSource?) {
        self.init(fallback: fallback, rowForKey: { [weak owner] in owner?.rowItem?($0) }, topicChanged: ChatLoomDrawnRichTextRefresh.invalidate)
    }

    public init(fallback: LoomImageSource? = nil, rowForKey: @escaping (Int) -> HostedRowItem?,
                topicColor: ((any ChatDrawnTopicSeparatorRow) -> NSColor)? = nil, topicChanged: @escaping (HostedRowItem) -> Void) {
        self.fallback = fallback
        self.rowForKey = rowForKey
        self.topicColor = topicColor
        self.topicChanged = topicChanged
    }

    func animatedTemplate(_ id: Int64) -> Bool? { animatedTopics[id] }

    public static func topic(_ row: HostedRowItem?) -> (id: Int64, info: Message.AssociatedThreadInfo)? {
        guard let row = row as? any ChatDrawnTopicSeparatorRow, case let .topicSeparator(_, .topic(id, info), _, _) = row.drawnTopicEntry else { return nil }
        return (id, info)
    }

    private static func avatar(_ row: HostedRowItem?) -> (Peer, Account, NSFont)? {
        if let row = row as? any ChatDrawnEventLogServiceRow, let peer = row.drawnEventLogAvatarPeer {
            return (peer, row.drawnEventLogContext.account, .avatar(.short))
        }
        if let row = row as? any ChatDrawnTopicSeparatorRow, let context = row.drawnTopicContext,
           case let .topicSeparator(_, .peer(peer), _, _) = row.drawnTopicEntry {
            return (peer._asPeer(), context.account, .avatar(10))
        }
        return nil
    }

    public static func name(_ asset: ChatLoomDrawnService.Asset, key: Int, item: HostedRowItem?, topicColor: NSColor? = nil) -> String {
        let identity: String
        switch asset {
        case .photo:
            identity = (item as? any ChatDrawnEventLogServiceRow)?.drawnEventLogImage?.representations.last?.resource.id.stringRepresentation ?? ""
        case .topicAvatar, .logAvatar:
            if let (peer, _, _) = avatar(item) {
                let photo = peer.smallProfileImage?.resource.id.stringRepresentation ?? ""
                identity = "\(peer.id.toInt64()):\(photo):\(String(describing: peer.namePeerColor)):\(peerDisplayLetters(peer))"
            } else {
                identity = ""
            }
        case .topicIcon:
            if let topic = topic(item), let row = item as? any ChatDrawnTopicSeparatorRow {
                identity = "\(topic.id):\(topic.info.icon ?? 0):\(topic.info.iconColor):\(topic.info.title.prefix(1)):\((topicColor ?? row.drawnTopicColor).argb)"
            } else {
                identity = ""
            }
        }
        return "\(prefix)\(asset.rawValue):\(key):\(identity)"
    }

    private func row(_ token: String) -> HostedRowItem? {
        guard let key = token.split(separator: ":", maxSplits: 1).first.flatMap({ Int($0) }) else { return nil }
        return rowForKey(key)
    }

    public func handles(_ name: String) -> Bool {
        name == Self.applicationIconName || name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    private static func applicationIcon(size: CGSize, scale: CGFloat) -> CGImage? {
        return Platform.current.application.icon?.bitmap(pixelSize: CGSize(width: size.width * scale, height: size.height * scale))
    }

    public func appliesTransforms(_ name: String) -> Bool {
        if name.hasPrefix(Self.prefix) { return name.hasPrefix(Self.prefix + "photo:") }
        return fallback?.appliesTransforms(name) == true
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == Self.applicationIconName {
            update(Self.applicationIcon(size: size, scale: scale), false)
            return nil
        }
        guard name.hasPrefix(Self.prefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        let token = name.dropFirst(Self.prefix.count).split(separator: ":", maxSplits: 1)
        guard token.count == 2, let asset = ChatLoomDrawnService.Asset(rawValue: String(token[0])),
              let row = row(String(token[1])) else { return nil }
        switch asset {
        case .photo:
            return photos.loadImage(LoomMediaImages.name(String(token[1])), size: size, scale: scale, options: options, update: update)
        case .topicAvatar, .logAvatar:
            guard let (peer, account, font) = Self.avatar(row) else { return nil }
            let load = (ChatLoomDrawnRichImages.signal(peer, account: account, size: size, scale: scale, font: font)
                |> deliverOnMainQueue).start(next: { image, animated in update(image, animated) })
            return LoomImageRequest { load.dispose() }
        case .topicIcon:
            guard let topic = Self.topic(row), let item = row as? any ChatDrawnTopicSeparatorRow, let context = item.drawnTopicContext else { return nil }
            let color = topicColor?(item) ?? item.drawnTopicColor
            if let id = topic.info.icon, id != 0 {
                let files = context.inlinePacksContext.load(fileId: id) |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue
                let signal = files |> mapToSignal { [weak self, weak row] file -> Signal<CGImage?, NoError> in
                    guard let file else { return .complete() }
                    if file.isAnimatedSticker || file.isVideoSticker || file.isWebm {
                        guard let self, let row else { return .complete() }
                        if self.animatedTopics.count >= 256 { self.animatedTopics.removeAll(keepingCapacity: true) }
                        self.animatedTopics[id] = file.isCustomTemplateEmoji
                        DispatchQueue.main.async { [weak self, weak row] in
                            if let row { self?.topicChanged(row) }
                        }
                        return .complete()
                    }
                    return ChatLoomDrawnWebpageMedia.emojiImage(file, account: context.account, size: size, scale: scale, textColor: color)
                }
                let load = (signal |> deliverOnMainQueue).start(next: { update($0, false) })
                return LoomImageRequest { load.dispose() }
            }
            guard let file = TelegramUtilsHooks.shared.topicFile?(topic.info.title, topic.info.iconColor, topic.id == 1) else { return nil }
            if let resource = file.resource as? LocalBundleResource {
                update(TelegramVectorIcons.named(resource.name)?.precomposed(resource.color, scale: scale), false)
                return nil
            }
            guard let resource = file.resource as? ForumTopicIconResource else { return nil }
            let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size, scale: scale)
            let signal = makeTopicIcon(resource.title, bgColors: resource.bgColors, strokeColors: resource.strokeColors)
                |> map { $0.execute(arguments, $0.data)?.makeImage() }
            let load = (signal |> deliverOnMainQueue).start(next: { update($0, false) })
            return LoomImageRequest { load.dispose() }
        }
    }
}
