import Colors
import InlineStickerLayer
import Foundation; import InputTextView
import HostedRows
import LoomCore
import LoomUI; import PlatformServices
import SwiftSignalKit

extension ChatLoomBubbleFamilies {
    public static let serviceCards = ChatLoomBubbleFamilies(rawValue: 1 << 56)
    public static let callRows = ChatLoomBubbleFamilies(rawValue: 1 << 57)
    public static let activityRows = ChatLoomBubbleFamilies(rawValue: 1 << 58)
    public static let emptyPeer = ChatLoomBubbleFamilies(rawValue: 1 << 59)
    public static let cards: ChatLoomBubbleFamilies = [.serviceCards, .callRows, .activityRows, .emptyPeer]
}

public struct ChatLoomDrawnCard {
    public enum Kind: String {
        case suggestPhoto
        case photoUpdate
        case wallpaper
        case story
        case gift
        case suggestPost
        case suggestPostHeader
        case setTheme
        case offer
        case birthday
        case community
        case copyProtection
        case call
        case activity
        case assistantWidget
        case emptyPeer
    }

    public enum Layer {
        case fill(CGRect, PlatformColor, radius: CGFloat)
        case path(String, CGRect, fill: PlatformColor)
        case blur(CGRect, tint: PlatformColor, radius: CGFloat, opacity: CGFloat, mask: LoomPixelImage?)
        case storyRing(CGRect, seen: PlatformColor?)
        case picture(LoomPixelImage, CGRect, flipped: Bool, caps: PlatformEdgeInsets? = nil)
        case imageSource(String, CGRect)
        case giftRibbon(text: String, colors: [PlatformColor], glass: Bool)
        case text(ChatDrawnSelectableText, CGPoint)
        case media(String, CGRect)
        case shimmer(CGRect, background: PlatformColor, radius: CGFloat)
        case radial(CGRect, progress: Double, background: PlatformColor, foreground: PlatformColor)
        case glass(CGRect, tint: PlatformColor, radius: CGFloat, chrome: Bool = false)
        case hover(CGRect, color: PlatformColor, radius: CGFloat, tooltip: String?)
        case tap(CGRect, String)
        indirect case animated(Layer, Value)
    }

    public struct Group {
        public let id: String
        public let frame: CGRect
        public var radius: CGFloat = 0
        public var clips = false
        public var appears = false
        public var opacity: CGFloat = 1
        public var transition: String? = nil
        public var animation: (duration: Double, curve: String)? = nil
        public var keyframes: Value? = nil
        public var layers: [Layer] = []
    }

    public struct Env {
        public let key: Int
        public let state: ChatLoomDrawnCardState?

        public static let detached = Env(key: 0, state: nil)

        public init(key: Int, state: ChatLoomDrawnCardState?) {
            self.key = key
            self.state = state
        }
    }

    public static let sourcePrefix = "chatcard:"

    public let kind: Kind
    public var groups: [Group] = []
    public var regions: [(name: String, frame: CGRect)] = []
    public var families: ChatLoomBubbleFamilies
    public var textRoles: [ObjectIdentifier: (role: ChatLoomDrawnText.Role, selectable: Bool)] = [:]
    public var chrome: ChatLoomDrawnRowChrome?
    public var chromeRegions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = []
    public var hostEmoji: Set<ObjectIdentifier> = []
    private var hitFrames: [ObjectIdentifier: CGRect] = [:]

    public init(kind: Kind, families: ChatLoomBubbleFamilies) {
        self.kind = kind
        self.families = families
    }

    public mutating func open(_ id: String, frame: CGRect, radius: CGFloat = 0, clips: Bool = false, appears: Bool = false, opacity: CGFloat = 1,
                       transition: String? = nil, animation: (duration: Double, curve: String)? = nil, keyframes: Value? = nil) {
        groups.append(Group(id: id, frame: frame, radius: radius, clips: clips, appears: appears, opacity: opacity,
                            transition: transition, animation: animation, keyframes: keyframes))
    }

    public mutating func add(_ layer: Layer) {
        if groups.isEmpty { open("row", frame: .zero) }
        groups[groups.count - 1].layers.append(layer)
    }

    public mutating func region(_ name: String, _ frame: CGRect) {
        let origin = groups.last?.frame.origin ?? .zero
        regions.append((name, frame.offsetBy(dx: origin.x, dy: origin.y)))
    }

    public var registeredAnchors: [(id: String, frame: CGRect)] {
        regions.filter { $0.name != "reactions" }.map { (id: Self.anchorPrefix + $0.name, frame: $0.frame) }
    }

    public mutating func addText(_ layout: ChatDrawnSelectableText, at origin: CGPoint, hitFrame: CGRect) {
        add(.text(layout, origin))
        hitFrames[ObjectIdentifier(layout)] = hitFrame
    }

    public mutating func role(_ layout: ChatDrawnSelectableText, _ role: ChatLoomDrawnText.Role, selectable: Bool = false) {
        textRoles[ObjectIdentifier(layout)] = (role, selectable)
    }

    public mutating func embedEmoji(_ layout: ChatDrawnSelectableText) {
        guard ChatLoomDrawnHostText.hasUnplacedEmoji(layout) else { return }
        hostEmoji.insert(ObjectIdentifier(layout))
    }

    static func hostLayout(_ text: ChatDrawnSelectableText, palette: Int, links: [(range: NSRange, target: String)], embedsEmoji: Bool) -> LoomHostTextLayout? {
        switch ChatDrawnTextKind(text) {
        case let .label(label):
            return ChatLoomPreparedText(label, emojiPolicy: .framesCount(1)).hostLayout(drawsEmoji: embedsEmoji)?.withLinks(links, paletteIdentity: palette)
        case let .hosted(hosted):
            return hosted.hostLayout(paletteIdentity: palette, links: links)
        }
    }

    public var drawnTexts: [ChatLoomDrawnText] {
        let own = interactiveTexts
        let chromeTexts = chrome?.texts ?? []
        var result = own.filter { $0.role != .time }
        result += chromeTexts.filter { $0.role != .time }
        if let date = chromeTexts.last(where: { $0.role == .time }) {
            result.append(date)
        } else {
            result += own.filter { $0.role == .time }
        }
        return result
    }

    public var interactiveTexts: [ChatLoomDrawnText] {
        var seen = Set<ObjectIdentifier>()
        return groups.flatMap { group in
            group.layers.compactMap { layer -> ChatLoomDrawnText? in
                guard case let .text(layout, origin) = layer, seen.insert(ObjectIdentifier(layout)).inserted else { return nil }
                let role = textRoles[ObjectIdentifier(layout)] ?? (.other, false)
                let frame = CGRect(origin: CGPoint(x: origin.x + group.frame.minX, y: origin.y + group.frame.minY), size: layout.layoutSize)
                let hitFrame = hitFrames[ObjectIdentifier(layout)]?.offsetBy(dx: group.frame.minX, dy: group.frame.minY)
                return ChatLoomDrawnText(frame: frame, hitFrame: hitFrame, layout: layout, role: role.role, selectable: role.selectable)
            }
        }
    }

    private var spoilerRuns: [ChatLoomDrawnTextRun] {
        interactiveTexts.flatMap { text in
            (text.layout as? TelegramTextLayout).map { ChatLoomDrawnHostText.runs(part: "", layout: $0, origin: text.frame.origin, fold: nil).filter { $0.kind == .spoiler } } ?? []
        }
    }

    public var texts: [ChatDrawnSelectableText] {
        func collect(_ layers: [Layer]) -> [ChatDrawnSelectableText] {
            layers.flatMap { layer -> [ChatDrawnSelectableText] in
                switch layer {
                case let .text(layout, _): return [layout]
                case let .animated(inner, _): return collect([inner])
                default: return []
                }
            }
        }
        return groups.flatMap { collect($0.layers) }
    }

    public var media: [(token: String, frame: CGRect)] {
        groups.flatMap { group in
            group.layers.compactMap { layer -> (String, CGRect)? in
                if case let .media(token, frame) = layer { return (token, frame.offsetBy(dx: group.frame.minX, dy: group.frame.minY)) }
                return nil
            }
        }
    }

    public static func centeredX(_ width: CGFloat, in container: CGFloat) -> CGFloat {
        CGFloat(roundf(Float((container - width) / 2.0)))
    }
}

extension ChatLoomDrawnCard {
    public static let anchorPrefix = "card:"
}

public protocol ChatLoomDrawnCardList: AnyObject {
    func item(for key: Int) -> HostedRowItem?
    func republishDrawn(keys: Set<Int>)
}

public final class ChatLoomDrawnCardState {
    public weak var list: (any ChatLoomDrawnCardList)?
    private struct Slot: Hashable {
        let key: Int
        let id: String
    }

    private var disposables: [Slot: Disposable] = [:]
    private var values: [Slot: Any] = [:]

    deinit {
        disposables.values.forEach { $0.dispose() }
    }

    public func observe<T: Equatable>(_ key: Int, _ id: String, signal: () -> Signal<T, NoError>) {
        let slot = Slot(key: key, id: id)
        guard disposables[slot] == nil else { return }
        let disposable = MetaDisposable()
        disposables[slot] = disposable
        disposable.set((signal() |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            let previous = self.values[slot] as? T
            self.values[slot] = value
            if previous != value { self.list?.republishDrawn(keys: [key]) }
        }))
    }

    public func sweep(alive: Set<Int>) {
        for (slot, disposable) in disposables where !alive.contains(slot.key) {
            disposable.dispose()
            disposables[slot] = nil
            values[slot] = nil
        }
    }
}

extension ChatLoomDrawnCard {
    private static let rowShape = LoomShape.of(sorted: ["card", "chrome", "groups", "kind"])
    private static let groupShape = LoomShape.of(sorted: ["a", "ac", "ad", "clip", "h", "id", "kf", "layers", "o", "r", "tr", "w", "x", "y"])
    private static let layerShape = LoomShape.of(sorted: [
        "c", "h", "items", "k", "kf", "m", "mh", "mw", "o", "r", "s", "t", "tip", "v", "w", "x", "y"
    ])
    public static func zeroed(_ layer: Layer) -> (layer: Layer, frame: CGRect)? {
        switch layer {
        case let .text(layout, origin):
            return (.text(layout, .zero), CGRect(origin: origin, size: layout.layoutSize))
        case let .fill(rect, color, radius):
            return (.fill(CGRect(origin: .zero, size: rect.size), color, radius: radius), rect)
        case let .picture(image, rect, flipped, caps):
            return flipped ? nil : (.picture(image, CGRect(origin: .zero, size: rect.size), flipped: false, caps: caps), rect)
        case let .media(token, rect):
            return (.media(token, CGRect(origin: .zero, size: rect.size)), rect)
        default:
            return nil
        }
    }
    public func admit(key: Int, prefix: String, palette: Int, owner: ChatLoomDrawnRows,
               remainingEntries: Int, remainingCost: Int) -> ChatLoomTextBubble.Admission {
        let registry = owner.registry
        var links: [String: ChatLoomTextBubble.Link] = [:]
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        var hostIDs: [ObjectIdentifier: Int] = [:]
        for layout in texts {
            guard hostIDs[ObjectIdentifier(layout)] == nil else { continue }
            let id = "\(prefix).\(batch.count)"
            let table = ChatLoomTextBubble.links(layout, prefix: id)
            guard let host = Self.hostLayout(layout, palette: palette, links: table.ranges, embedsEmoji: hostEmoji.contains(ObjectIdentifier(layout))) else { return .unsupported }
            links.merge(table.values) { current, _ in current }
            hostIDs[ObjectIdentifier(layout)] = batch.count
            batch.append((id, host))
        }
        return ChatLoomAdmittedTexts.withAdmission(batch, in: registry, remainingEntries: remainingEntries,
                                                    remainingCost: remainingCost) { admitted in
            owner.cardState.sweep(alive: owner.realizedKeys.union([key]))
            guard let spans = admitted.makeSpans() else { return .generationRejected }
            func layer(_ type: String, _ rect: CGRect, color: Value = .null, radius: CGFloat = 0, opacity: CGFloat = 1, source: Value = .null,
                       mask: Value = .null, maskSize: CGSize = .zero, items: Value = .null,
                       secondary: Value = .null, progress: Double = 0, tip: Value = .null, keyframes: Value = .null) -> Value {
                .record(LoomRecord(shape: Self.layerShape, values: [
                    color, ChatLoomDrawnRecord.number(rect.height), items, secondary, keyframes,
                    mask, ChatLoomDrawnRecord.number(maskSize.height), ChatLoomDrawnRecord.number(maskSize.width),
                    ChatLoomDrawnRecord.number(opacity), ChatLoomDrawnRecord.number(radius), source, .string(type),
                    tip, .double(progress), ChatLoomDrawnRecord.number(rect.width), ChatLoomDrawnRecord.number(rect.minX), ChatLoomDrawnRecord.number(rect.minY)
                ]))
            }
            func encode(_ item: Layer) -> Value? {
                switch item {
                case let .fill(rect, color, radius):
                    return layer("fill", rect, color: .string(ChatLoomTextBubble.color(color)), radius: radius)
                case let .path(path, rect, fill):
                    return layer("path", rect, color: .string(ChatLoomTextBubble.color(fill)), source: .string(path))
                case let .blur(rect, tint, radius, opacity, mask):
                    if let mask {
                        guard let name = owner.images.artwork(mask) else { return nil }
                        return layer("blurMask", rect, color: .string(ChatLoomTextBubble.color(tint)), radius: radius, opacity: opacity,
                                     mask: .string(name), maskSize: mask.backingSize)
                    }
                    return layer("blur", rect, color: .string(ChatLoomTextBubble.color(tint)), radius: radius, opacity: opacity)
                case let .storyRing(rect, seen):
                    return layer("storyRing", rect, color: ChatLoomDrawnRecord.color(seen))
                case let .picture(image, rect, flipped, caps):
                    guard let name = owner.images.artwork(image) else { return nil }
                    return layer(flipped ? "flip" : "img", rect, source: .string(name), mask: caps.map { .string("slice \($0.top) \($0.left) \($0.bottom) \($0.right)") } ?? .null)
                case let .imageSource(name, rect):
                    return layer("img", rect, source: .string(name))
                case let .giftRibbon(text, colors, glass):
                    return .record(["t": .string("giftRibbon"), "text": .string(text), "glass": .bool(glass),
                                    "colors": .list(colors.map { ChatLoomDrawnRecord.color($0) })])
                case let .text(layout, origin):
                    guard let index = hostIDs[ObjectIdentifier(layout)], index < spans.count else { return nil }
                    return layer("text", CGRect(origin: origin, size: .zero), source: spans[index])
                case let .media(token, rect):
                    return layer("media", rect, source: .string("\(Self.sourcePrefix)\(key):\(token)"))
                case let .shimmer(rect, background, radius):
                    return layer("shimmer", rect, color: .string(ChatLoomTextBubble.color(background)), radius: radius)
                case let .radial(rect, progress, background, foreground):
                    return layer("radial", rect, color: .string(ChatLoomTextBubble.color(background)),
                                 secondary: .string(ChatLoomTextBubble.color(foreground)), progress: progress)
                case let .glass(rect, tint, radius, chrome):
                    return layer(chrome ? "glassChrome" : "glass", rect, color: .string(ChatLoomTextBubble.color(tint)), radius: radius)
                case let .hover(rect, color, radius, tooltip):
                    return layer("hover", rect, color: .string(ChatLoomTextBubble.color(color)), radius: radius, tip: tooltip.map { .string($0) } ?? .string(""))
                case let .tap(rect, region):
                    return layer("tap", rect, source: .string("\(Self.sourcePrefix)\(key):\(region)"))
                case let .animated(inner, keyframes):
                    guard let zeroed = Self.zeroed(inner), let value = encode(zeroed.layer) else { return nil }
                    return layer("anim", zeroed.frame, items: .list([value]), keyframes: keyframes)
                }
            }
            var groupValues: [Value] = []
            for group in groups {
                var values: [Value] = []
                for item in group.layers {
                    guard let value = encode(item) else {
                        if case .text = item { return .unsupported }
                        return .imagesRejected
                    }
                    values.append(value)
                }
                groupValues.append(.record(LoomRecord(shape: Self.groupShape, values: [
                    .bool(group.appears), .string(group.animation?.curve ?? "easeOut"), .double(group.animation?.duration ?? 0),
                    .bool(group.clips), ChatLoomDrawnRecord.number(group.frame.height), .string(group.id),
                    group.keyframes ?? .null, .list(values),
                    ChatLoomDrawnRecord.number(group.opacity), ChatLoomDrawnRecord.number(group.radius),
                    group.transition.map { .string($0) } ?? .null,
                    ChatLoomDrawnRecord.number(group.frame.width), ChatLoomDrawnRecord.number(group.frame.minX), ChatLoomDrawnRecord.number(group.frame.minY)
                ])))
            }
            guard let attachedChrome = ChatLoomDrawnRowChrome.admitAttachment(chrome, key: key, prefix: prefix, palette: palette,
                                                                             images: owner.images, body: admitted, links: &links) else { return .unsupported }
            let value = Value.record(LoomRecord(shape: Self.rowShape, values: [.bool(true), attachedChrome.value, .list(groupValues), .string(kind.rawValue)]))
            var registeredRegions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = regions.filter { $0.name == "reactions" }.map { (region: .reactions, frame: $0.frame) }
            registeredRegions += chromeRegions
            let spoilers = spoilerRuns
            registeredRegions += spoilers.map { (region: $0.region, frame: $0.frame) }
            var registered = admitted.registered(value, chrome: attachedChrome, links: links, regions: registeredRegions, families: families)
            registered.texts = drawnTexts
            registered.textRuns = spoilers
            registered.anchors = registeredAnchors
            return .registered(registered)
        }
    }
}

extension ChatLoomDrawnRows {
    public func acceptsCard(_ row: ChatLoomDrawnCard) -> Bool {
        families.isSuperset(of: row.families) && (!row.families.contains(.reactions) || rowItem != nil)
    }
}
