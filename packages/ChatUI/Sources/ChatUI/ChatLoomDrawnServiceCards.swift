import Cocoa
import ChatHistoryModel
import InlineStickerLayer
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
import HostedRows
import TGUIKit

extension ChatLoomBubbleFamilies {
    public static let serviceCards = ChatLoomBubbleFamilies(rawValue: 1 << 56)
    public static let callRows = ChatLoomBubbleFamilies(rawValue: 1 << 57)
    public static let activityRows = ChatLoomBubbleFamilies(rawValue: 1 << 58)
    public static let emptyPeer = ChatLoomBubbleFamilies(rawValue: 1 << 59)
    public static let cards: ChatLoomBubbleFamilies = [.serviceCards, .callRows, .activityRows, .emptyPeer]
}

struct ChatLoomDrawnCard {
    enum Kind: String {
        case suggestPhoto
        case photoUpdate
        case wallpaper
        case story
        case gift
        case channels
        case suggestPost
        case suggestPostHeader
        case setTheme
        case birthday
        case community
        case copyProtection
        case call
        case activity
        case assistantWidget
        case emptyPeer
    }

    enum Layer {
        case fill(CGRect, NSColor, radius: CGFloat)
        case blur(CGRect, tint: NSColor, radius: CGFloat, opacity: CGFloat, mask: CGImage?)
        case picture(CGImage, CGRect, flipped: Bool)
        case imageSource(String, CGRect)
        case text(TextViewLayout, CGPoint)
        case media(String, CGRect)
        case shimmer(CGRect, background: NSColor, radius: CGFloat)
        case bubble(ChatLoomBubbleBackdrop, fillMode: String)
        case radial(CGRect, progress: Double, background: NSColor, foreground: NSColor)
        case glass(CGRect, tint: NSColor, radius: CGFloat, chrome: Bool = false)
        case hover(CGRect, color: NSColor, radius: CGFloat, tooltip: String?)
        case tap(CGRect, String)
        indirect case strip(CGRect, contentWidth: CGFloat, items: [Layer])
        indirect case animated(Layer, Keyframes)
    }

    struct Keyframes: Equatable {
        var base: Double = 1
        var opacity: [Double] = []
        var opacityTimes: [Double] = []
        var opacityDuration: Double = 0.2
        var opacityCurve = "linear"
        var mask: [Double] = []
        var maskTimes: [Double] = []
        var maskDuration: Double = 0.2
        var maskSince: Double = 0
        var blur: [Double] = []
        var blurDuration: Double = 0.2
        var scale: [Double] = []
        var x: [Double] = []
        var y: [Double] = []
        var times: [Double] = []
        var duration: Double = 0.2
        var curve = "linear"
        var anchor = CGPoint(x: 0, y: 0)
        var since: Double = 0
        var delay: Double = 0
        var repeats = false
    }

    struct Group {
        let id: String
        let frame: CGRect
        var radius: CGFloat = 0
        var clips = false
        var appears = false
        var opacity: CGFloat = 1
        var transition: String? = nil
        var animation: (duration: Double, curve: String)? = nil
        var keyframes: Keyframes? = nil
        var layers: [Layer] = []
    }

    struct Env {
        let key: Int
        let state: ChatLoomDrawnCardState?

        static let detached = Env(key: 0, state: nil)
    }

    static let sourcePrefix = "chatcard:"

    let kind: Kind
    var groups: [Group] = []
    var regions: [(name: String, frame: CGRect)] = []
    var anchors: [(name: String, frame: CGRect)] = []
    var families: ChatLoomBubbleFamilies
    var textRoles: [ObjectIdentifier: (role: ChatLoomDrawnText.Role, selectable: Bool)] = [:]
    var chrome: ChatLoomDrawnRowChrome?
    var chromeRegions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = []
    var hostEmoji: Set<ObjectIdentifier> = []

    init(kind: Kind, families: ChatLoomBubbleFamilies) {
        self.kind = kind
        self.families = families
    }

    mutating func open(_ id: String, frame: CGRect, radius: CGFloat = 0, clips: Bool = false, appears: Bool = false, opacity: CGFloat = 1,
                       transition: String? = nil, animation: (duration: Double, curve: String)? = nil, keyframes: Keyframes? = nil) {
        groups.append(Group(id: id, frame: frame, radius: radius, clips: clips, appears: appears, opacity: opacity,
                            transition: transition, animation: animation, keyframes: keyframes))
    }

    mutating func add(_ layer: Layer) {
        if groups.isEmpty { open("row", frame: .zero) }
        groups[groups.count - 1].layers.append(layer)
    }

    mutating func region(_ name: String, _ frame: CGRect) {
        let origin = groups.last?.frame.origin ?? .zero
        regions.append((name, frame.offsetBy(dx: origin.x, dy: origin.y)))
    }

    mutating func anchor(_ name: String, _ frame: CGRect) {
        let origin = groups.last?.frame.origin ?? .zero
        anchors.append((name, frame.offsetBy(dx: origin.x, dy: origin.y)))
    }

    var registeredAnchors: [(id: String, frame: CGRect)] {
        (anchors + regions.filter { $0.name != "reactions" }).map { (id: Self.anchorPrefix + $0.name, frame: $0.frame) }
    }

    mutating func role(_ layout: TextViewLayout, _ role: ChatLoomDrawnText.Role, selectable: Bool = false) {
        textRoles[ObjectIdentifier(layout)] = (role, selectable)
    }

    mutating func embedEmoji(_ layout: TextViewLayout, offset: CGPoint = .zero, minWidth: CGFloat = 10) {
        guard !layout.embeddedItems.isEmpty else { return }
        ChatLoomDrawnHostText.setLegacy(ChatLoomDrawnHostText.Legacy(blurBackground: true, emojiPolicy: .framesCount(1), emojiOffset: offset, emojiMinWidth: minWidth), for: layout)
        hostEmoji.insert(ObjectIdentifier(layout))
    }

    static func hostLayout(_ layout: TextViewLayout, palette: Int, links: [(range: NSRange, target: String)], embedsEmoji: Bool,
                           families: ChatLoomBubbleFamilies) -> LoomHostTextLayout? {
        guard embedsEmoji else { return ChatLoomDrawnService.hostLayout(layout, paletteIdentity: palette, links: links) }
        guard layout.maskBlockImage.1 == nil, layout.blockQuotes.isEmpty, !layout.isBigEmoji, layout.cutout == nil,
              layout.maxGlyphDrawCount == nil, layout.selectedRange.range.location == NSNotFound,
              layout.additionalSelections.isEmpty, !layout.hasHexColorMarks, !layout.hasSpoilerRanges,
              let used = ChatLoomTextBubble.textFamilies(layout), families.isSuperset(of: used) else { return nil }
        return ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: palette, families: used, links: links)
    }

    var drawnTexts: [ChatLoomDrawnText] {
        let own = interactiveTexts
        let chromeTexts = chrome?.texts ?? []
        var result = own.filter { $0.role != .time }
        result += chromeTexts.filter { $0.role != .time }.map { ChatLoomDrawnText(frame: $0.frame, layout: $0.layout, role: .init($0.role), selectable: $0.selectable) }
        if let date = chromeTexts.last(where: { $0.role == .time }) {
            result.append(ChatLoomDrawnText(frame: date.frame, layout: date.layout, role: .time, selectable: false))
        } else {
            result += own.filter { $0.role == .time }
        }
        return result
    }

    var interactiveTexts: [ChatLoomDrawnText] {
        var seen = Set<ObjectIdentifier>()
        return groups.flatMap { group in
            group.layers.compactMap { layer -> ChatLoomDrawnText? in
                guard case let .text(layout, origin) = layer, seen.insert(ObjectIdentifier(layout)).inserted else { return nil }
                let role = textRoles[ObjectIdentifier(layout)] ?? (.other, false)
                let frame = CGRect(origin: CGPoint(x: origin.x + group.frame.minX, y: origin.y + group.frame.minY), size: layout.layoutSize)
                return ChatLoomDrawnText(frame: frame, layout: layout, role: role.role, selectable: role.selectable)
            }
        }
    }

    var texts: [TextViewLayout] {
        func collect(_ layers: [Layer]) -> [TextViewLayout] {
            layers.flatMap { layer -> [TextViewLayout] in
                switch layer {
                case let .text(layout, _): return [layout]
                case let .strip(_, _, items): return collect(items)
                case let .animated(inner, _): return collect([inner])
                default: return []
                }
            }
        }
        return groups.flatMap { collect($0.layers) }
    }

    var media: [(token: String, frame: CGRect)] {
        groups.flatMap { group in
            group.layers.compactMap { layer -> (String, CGRect)? in
                if case let .media(token, frame) = layer { return (token, frame.offsetBy(dx: group.frame.minX, dy: group.frame.minY)) }
                return nil
            }
        }
    }

    @inline(__always)
    static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    @inline(__always)
    static func measured(_ layout: TextViewLayout) -> CGSize? {
        ChatLoomDrawnRecord.measured(layout)
    }

    static func centeredX(_ width: CGFloat, in container: CGFloat) -> CGFloat {
        CGFloat(roundf(Float((container - width) / 2.0)))
    }
}

extension ChatLoomDrawnCard {
    static func handles(_ item: HostedRowItem) -> Bool {
        item is ChatEmptyPeerItem || item is ChatCompactActivityItem || item is ChatCompactAssistantWidgetItem
    }

    static func family(of item: HostedRowItem) -> ChatLoomBubbleFamilies {
        if item is ChatEmptyPeerItem { return .emptyPeer }
        if item is ChatCompactActivityItem || item is ChatCompactAssistantWidgetItem { return .activityRows }
        return .callRows
    }

    static func presentation(of item: HostedRowItem) -> TelegramPresentationTheme? {
        (item as? ChatEmptyPeerItem)?.presentation ?? (item as? ChatCompactActivityItem)?.presentation ?? (item as? ChatCompactAssistantWidgetItem)?.presentation
    }

    static func make(_ row: HostedRowItem, width: CGFloat, env: Env = .detached, textOffset: CGFloat = 0, shape: ChatLoomBubbleShape = .masked) -> Self? {
        guard width.isFinite, width > 0, row.oldWidth == width else { return nil }
        let height = ChatLoomHistoryList.height(row)
        if let item = row as? ChatEmptyPeerItem { return emptyPeer(item, width: width, height: height, env: env) }
        if let item = row as? ChatCompactAssistantWidgetItem { return assistantWidget(item, width: width, height: height, env: env) }
        if let item = row as? ChatCompactActivityItem { return activity(item, width: width, height: height, env: env) }
        return nil
    }

    @discardableResult
    static func perform(_ region: String, item: HostedRowItem, morph: ((String) -> NSView?)? = nil) -> Bool {
        if let item = item as? ChatEmptyPeerItem { return performEmptyPeer(region, item: item) }
        if let item = item as? ChatCompactStoryMentionItem { return region == ChatCompactStoryMentionItem.openRegion && item.open() }
        if let item = item as? ChatCompactGiftCardItem { return item.perform(region) }
        if let item = item as? ChatCompactActionCardItem { return item.perform(region) }
        if let item = item as? ChatCompactPhotoUpdateItem { return region == ChatCompactPhotoUpdateItem.openRegion && item.open() }
        if let item = item as? ChatCompactAssistantWidgetItem { return performAssistantWidget(region, item: item) }
        if let item = item as? ChatCompactActivityItem { return performActivity(region, item: item) }
        return false
    }

    static func candidate(_ row: HostedRowItem?, key: Int, list: ChatLoomHistoryList, owner: ChatLoomDrawnRows?, width: ChatLoomHistoryList.DrawnWidth?,
                          theme: (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)?,
                          palette: Int?, eligible: Bool, promoted: Bool) -> ChatLoomDrawnRows.Candidate? {
        guard let row, handles(row), let owner, owner.families.contains(family(of: row)), eligible, !promoted, let width, let theme,
              let palette, theme.identity == palette, let presentation = presentation(of: row) else { return nil }
        guard width.isSettled, row.oldWidth == width.points else { return .staleWidth }
        let filter = presentation.contentFilter
        let filterID: AnyHashable? = filter.isIdentity ? nil : AnyHashable(filter)
        guard presentation.colors == theme.presentation.colors, presentation.fontSize == theme.presentation.fontSize,
              presentation.fonts.family == theme.presentation.fonts.family, filterID == theme.filterID else { return nil }
        let state = ChatLoomDrawnCardState.state(for: owner)
        state.list = list
        return make(row, width: width.points, env: Env(key: key, state: state), textOffset: owner.textOffset, shape: owner.shape).map { .card($0) }
    }

    static func regions(for item: HostedRowItem, width: CGFloat) -> [(name: String, frame: CGRect)] {
        make(item, width: width)?.regions ?? []
    }

    static func region(at point: CGPoint, item: HostedRowItem, width: CGFloat) -> String? {
        regions(for: item, width: width).last(where: { $0.frame.contains(point) })?.name
    }

    static let anchorPrefix = "card:"

}

extension ChatLoomDrawnCard {

    struct Button {
        let layout: TextViewLayout
        let size: CGSize

        func frame(centeredIn width: CGFloat, y: CGFloat) -> CGRect {
            CGRect(x: ChatLoomDrawnCard.centeredX(size.width, in: width), y: y, width: size.width, height: size.height)
        }

        func textOrigin(in frame: CGRect) -> CGPoint {
            let text = layout.layoutSize
            return CGPoint(x: frame.minX + round((frame.width - text.width) / 2.0), y: frame.minY + floor((frame.height - text.height) / 2.0))
        }
    }

    static func button(_ text: String, font: NSFont, color: NSColor, addition: NSSize) -> Button? {
        let layout = TextViewLayout(.initialize(string: text, color: color, font: font), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        layout.measure(width: .greatestFiniteMagnitude)
        guard let size = measured(layout) else { return nil }
        return Button(layout: layout, size: CGSize(width: size.width + addition.width, height: size.height + addition.height))
    }

    static func addButton(_ button: Button, frame: CGRect, background: NSColor, into card: inout Self, region: String = "button") {
        card.add(.fill(frame, background, radius: frame.height / 2))
        card.add(.text(button.layout, button.textOrigin(in: frame)))
        card.region(region, frame)
    }
}

final class ChatLoomDrawnCardState {
    weak var list: ChatLoomHistoryList?
    private struct Slot: Hashable {
        let key: Int
        let id: String
    }

    private var disposables: [Slot: Disposable] = [:]
    private var values: [Slot: Any] = [:]

    static func state(for owner: ChatLoomDrawnRows) -> ChatLoomDrawnCardState {
        owner.cardState
    }

    deinit {
        disposables.values.forEach { $0.dispose() }
    }

    func observe<T: Equatable>(_ key: Int, _ id: String, signal: () -> Signal<T, NoError>) {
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

    func sweep(alive: Set<Int>) {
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
        "assetScale", "c", "cw", "direct", "fm", "h", "items", "k", "kf", "m", "mh", "mw", "o", "r", "s", "slice", "t", "tip", "v", "w", "x", "y"
    ])
    private static let keyframesShape = LoomShape.of(sorted: [
        "ax", "ay", "b", "bd", "c", "d", "delay", "m", "md", "ms", "mt", "o", "ob", "oc", "od", "ot", "rep", "s", "since", "t", "x", "y"
    ])

    static func keyframesValue(_ k: Keyframes) -> Value {
        func list(_ values: [Double]) -> Value { .list(values.map { .double($0) }) }
        return .record(LoomRecord(shape: keyframesShape, values: [
            .double(Double(k.anchor.x)), .double(Double(k.anchor.y)), list(k.blur), .double(k.blurDuration), .string(k.curve), .double(k.duration),
            .double(k.delay), list(k.mask), .double(k.maskDuration), .double(k.maskSince), list(k.maskTimes), list(k.opacity), .double(k.base), .string(k.opacityCurve),
            .double(k.opacityDuration), list(k.opacityTimes), .bool(k.repeats), list(k.scale), .double(k.since), list(k.times), list(k.x), list(k.y)
        ]))
    }

    static func zeroed(_ layer: Layer) -> (layer: Layer, frame: CGRect)? {
        switch layer {
        case let .text(layout, origin):
            return (.text(layout, .zero), CGRect(origin: origin, size: layout.layoutSize))
        case let .fill(rect, color, radius):
            return (.fill(CGRect(origin: .zero, size: rect.size), color, radius: radius), rect)
        case let .picture(image, rect, flipped):
            return flipped ? nil : (.picture(image, CGRect(origin: .zero, size: rect.size), flipped: false), rect)
        case let .media(token, rect):
            return (.media(token, CGRect(origin: .zero, size: rect.size)), rect)
        default:
            return nil
        }
    }
    func admit(key: Int, revision: Int, prefix: String, palette: Int, owner: ChatLoomDrawnRows,
               remainingEntries: Int, remainingCost: Int) -> ChatLoomTextBubble.Admission {
        let registry = owner.registry
        var links: [String: ChatLoomTextBubble.Link] = [:]
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        var hostIDs: [ObjectIdentifier: Int] = [:]
        for layout in texts {
            guard hostIDs[ObjectIdentifier(layout)] == nil else { continue }
            let id = "\(prefix).\(batch.count)"
            let table = ChatLoomTextBubble.links(layout, prefix: id)
            guard let host = Self.hostLayout(layout, palette: palette, links: table.ranges, embedsEmoji: hostEmoji.contains(ObjectIdentifier(layout)),
                                             families: owner.families) else { return .unsupported }
            links.merge(table.values) { current, _ in current }
            hostIDs[ObjectIdentifier(layout)] = batch.count
            batch.append((id, host))
        }
        let admitted: ChatLoomAdmittedTexts
        switch ChatLoomAdmittedTexts.admit(batch, in: registry, remainingEntries: remainingEntries, remainingCost: remainingCost) {
        case let .success(result): admitted = result
        case let .failure(failure): return failure.admission
        }
        var committed = false
        defer {
            if !committed { admitted.unregister(from: registry) }
        }
        let cost = admitted.cost

        let store = ChatLoomDrawnService.state(for: owner).images
        store.sweep { owner.presentation(key: $0, revision: $1) != .null }
        ChatLoomDrawnCardState.state(for: owner).sweep(alive: owner.realizedKeys.union([key]))
        guard let spans = admitted.makeSpans() else { return .generationRejected }
        func layer(_ type: String, _ rect: CGRect, color: Value = .null, radius: CGFloat = 0, opacity: CGFloat = 1, source: Value = .null,
                   mask: Value = .null, maskSize: CGSize = .zero, fillMode: Value = .null, slice: Value = .null,
                   assetScale: CGFloat = 1, direct: Bool = false, contentWidth: CGFloat = 0, items: Value = .null,
                   secondary: Value = .null, progress: Double = 0, tip: Value = .null, keyframes: Value = .null) -> Value {
            .record(LoomRecord(shape: Self.layerShape, values: [
                ChatLoomDrawnRecord.number(assetScale), color, ChatLoomDrawnRecord.number(contentWidth), .bool(direct), fillMode,
                ChatLoomDrawnRecord.number(rect.height), items, secondary, keyframes,
                mask, ChatLoomDrawnRecord.number(maskSize.height), ChatLoomDrawnRecord.number(maskSize.width),
                ChatLoomDrawnRecord.number(opacity), ChatLoomDrawnRecord.number(radius), source, slice, .string(type),
                tip, .double(progress), ChatLoomDrawnRecord.number(rect.width), ChatLoomDrawnRecord.number(rect.minX), ChatLoomDrawnRecord.number(rect.minY)
            ]))
        }
        func encode(_ item: Layer) -> Value? {
            switch item {
            case let .fill(rect, color, radius):
                return layer("fill", rect, color: .string(ChatLoomTextBubble.color(color)), radius: radius)
            case let .blur(rect, tint, radius, opacity, mask):
                if let mask {
                    guard let name = store.admit(mask, key: key, revision: revision) else { return nil }
                    return layer("blurMask", rect, color: .string(ChatLoomTextBubble.color(tint)), radius: radius, opacity: opacity,
                                 mask: .string(name), maskSize: mask.backingSize)
                }
                return layer("blur", rect, color: .string(ChatLoomTextBubble.color(tint)), radius: radius, opacity: opacity)
            case let .picture(image, rect, flipped):
                guard let name = store.admit(image, key: key, revision: revision) else { return nil }
                return layer(flipped ? "flip" : "img", rect, source: .string(name))
            case let .imageSource(name, rect):
                return layer("img", rect, source: .string(name))
            case let .text(layout, origin):
                guard let index = hostIDs[ObjectIdentifier(layout)], index < spans.count else { return nil }
                return layer("text", CGRect(origin: origin, size: .zero), source: spans[index])
            case let .media(token, rect):
                return layer("media", rect, source: .string("\(Self.sourcePrefix)\(key):\(token)"))
            case let .shimmer(rect, background, radius):
                return layer("shimmer", rect, color: .string(ChatLoomTextBubble.color(background)), radius: radius)
            case let .bubble(backdrop, fillMode):
                guard let fill = store.admit(backdrop.fill, key: key, revision: revision),
                      let mask = store.admit(backdrop.mask, key: key, revision: revision) else { return nil }
                return layer("bubble", backdrop.frame, source: .string(fill), mask: .string(mask), fillMode: .string(fillMode),
                             slice: .string(backdrop.slice), assetScale: backdrop.assetScale, direct: owner.shape == .direct)
            case let .radial(rect, progress, background, foreground):
                return layer("radial", rect, color: .string(ChatLoomTextBubble.color(background)),
                             secondary: .string(ChatLoomTextBubble.color(foreground)), progress: progress)
            case let .glass(rect, tint, radius, chrome):
                return layer(chrome ? "glassChrome" : "glass", rect, color: .string(ChatLoomTextBubble.color(tint)), radius: radius)
            case let .hover(rect, color, radius, tooltip):
                return layer("hover", rect, color: .string(ChatLoomTextBubble.color(color)), radius: radius, tip: tooltip.map { .string($0) } ?? .string(""))
            case let .tap(rect, region):
                return layer("tap", rect, source: .string("\(Self.sourcePrefix)\(key):\(region)"))
            case let .strip(rect, contentWidth, items):
                var values: [Value] = []
                for item in items {
                    guard let value = encode(item) else { return nil }
                    values.append(value)
                }
                return layer("strip", rect, contentWidth: contentWidth, items: .list(values))
            case let .animated(inner, keyframes):
                guard let zeroed = Self.zeroed(inner), let value = encode(zeroed.layer) else { return nil }
                return layer("anim", zeroed.frame, items: .list([value]), keyframes: Self.keyframesValue(keyframes))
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
                group.keyframes.map(Self.keyframesValue) ?? .null, .list(values),
                ChatLoomDrawnRecord.number(group.opacity), ChatLoomDrawnRecord.number(group.radius),
                group.transition.map { .string($0) } ?? .null,
                ChatLoomDrawnRecord.number(group.frame.width), ChatLoomDrawnRecord.number(group.frame.minX), ChatLoomDrawnRecord.number(group.frame.minY)
            ])))
        }
        var chromeValue: Value = .null
        var chromeRegistrations: [ChatLoomTextBubble.Registration] = []
        var chromeCost = 0
        if let chrome {
            guard let admittedChrome = chrome.admit(key: key, prefix: "\(prefix).c", palette: palette, registry: registry, images: owner.images,
                                                    remainingEntries: remainingEntries - batch.count, remainingCost: remainingCost - cost) else { return .unsupported }
            chromeValue = admittedChrome.value
            chromeRegistrations = admittedChrome.registrations
            chromeCost = admittedChrome.cost
            links.merge(admittedChrome.links) { current, _ in current }
        }
        let value = Value.record(LoomRecord(shape: Self.rowShape, values: [.bool(true), chromeValue, .list(groupValues), .string(kind.rawValue)]))
        let registrations = admitted.registrations(appending: chromeRegistrations)
        committed = true
        var registeredRegions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = regions.filter { $0.name == "reactions" }.map { (region: .reactions, frame: $0.frame) }
        registeredRegions += chromeRegions
        var registered = ChatLoomTextBubble.Registered(verificationSnapshot: nil, value: value, registrations: registrations,
                                                       cost: cost + chromeCost, links: links,
                                                       regions: registeredRegions,
                                                       families: families)
        registered.texts = drawnTexts
        registered.anchors = registeredAnchors
        return .registered(registered)
    }
}

extension ChatLoomDrawnRows {
    func acceptsCard(_ row: ChatLoomDrawnCard) -> Bool {
        families.isSuperset(of: row.families) && (!row.families.contains(.reactions) || rowItem != nil)
    }
}
