import InlineStickerLayer
import Cocoa
import ChatCore
import ChatModeTypes
import ColorPalette
import CoreText
import InputTextView
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
import HostedRows
import LoomAppKit; import ColorEquality; import FoundationUtils
import InputView

public enum ChatLoomBubbleShape: String {
    case masked
    case direct
}

public struct ChatLoomAdmittedTexts {
    public enum Failure: Error, Equatable {
        case textRejected
        case generationRejected

        public var admission: ChatLoomTextBubble.Admission {
            switch self {
            case .textRejected: return .textRejected
            case .generationRejected: return .generationRejected
            }
        }
    }

    public let batch: [(id: String, layout: LoomHostTextLayout)]
    public let generations: [UInt64]
    public let cost: Int
    let registry: LoomHostText
    let remainingEntries: Int
    let remainingCost: Int

    public var registrations: [ChatLoomTextBubble.Registration] {
        registrations(appending: [])
    }

    public func registrations(appending extra: [ChatLoomTextBubble.Registration]) -> [ChatLoomTextBubble.Registration] {
        var result: [ChatLoomTextBubble.Registration] = []
        result.reserveCapacity(batch.count + extra.count)
        for index in batch.indices {
            result.append(ChatLoomTextBubble.Registration(id: batch[index].id, gen: generations[index]))
        }
        result.append(contentsOf: extra)
        return result
    }

    func registered(_ value: Value, chrome: ChatLoomDrawnRowChrome.Admitted, links: [String: ChatLoomTextBubble.Link],
                    regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)], families: ChatLoomBubbleFamilies) -> ChatLoomTextBubble.Registered {
        .init(value: value, registrations: registrations(appending: chrome.registrations),
              cost: cost + chrome.cost, links: links, regions: regions, families: families)
    }

    public func makeSpans() -> [Value]? {
        var result: [Value] = []
        result.reserveCapacity(batch.count)
        for index in batch.indices {
            guard let generation = Int(exactly: generations[index]) else { return nil }
            let part = batch[index]
            result.append(LoomHostText.spans(id: part.id, generation: generation, text: part.layout.string as String))
        }
        return result
    }

    public func unregister(from registry: LoomHostText) {
        for part in batch {
            registry.unregister(part.id)
        }
    }

    public static func admit(
        _ batch: [(id: String, layout: LoomHostTextLayout)],
        in registry: LoomHostText,
        remainingEntries: Int,
        remainingCost: Int,
        requireSpanGenerations: Bool = true,
        observeAdmission: ((Int) -> Void)? = nil
    ) -> Result<ChatLoomAdmittedTexts, Failure> {
        guard batch.count <= remainingEntries else { return .failure(.textRejected) }
        let priorCost = registry.cost
        let generations: [UInt64]
        let physicalCost: Int
        if batch.isEmpty {
            generations = []
            physicalCost = priorCost
        } else {
            guard let admitted = registry.admit(batch) else { return .failure(.textRejected) }
            generations = admitted
            physicalCost = registry.cost
        }
        observeAdmission?(physicalCost)
        let cost = physicalCost - priorCost
        guard cost <= remainingCost else {
            for part in batch { registry.unregister(part.id) }
            return .failure(.textRejected)
        }
        if requireSpanGenerations {
            for generation in generations where Int(exactly: generation) == nil {
                for part in batch { registry.unregister(part.id) }
                return .failure(.generationRejected)
            }
        }
        return .success(ChatLoomAdmittedTexts(batch: batch, generations: generations, cost: cost, registry: registry,
                                              remainingEntries: remainingEntries, remainingCost: remainingCost))
    }

    static func withAdmission(
        _ batch: [(id: String, layout: LoomHostTextLayout)],
        in registry: LoomHostText,
        remainingEntries: Int,
        remainingCost: Int,
        observeAdmission: ((Int) -> Void)? = nil,
        publish: (Self) -> ChatLoomTextBubble.Admission
    ) -> ChatLoomTextBubble.Admission {
        switch admit(batch, in: registry, remainingEntries: remainingEntries, remainingCost: remainingCost,
                     observeAdmission: observeAdmission) {
        case let .failure(failure):
            return failure.admission
        case let .success(admitted):
            let result = publish(admitted)
            if case .registered = result { return result }
            admitted.unregister(from: registry)
            return result
        }
    }
}

public struct ChatLoomImageResource {
    public let signal: Signal<ImageDataTransformation, NoError>
    public let arguments: TransformImageArguments
    public let cached: Signal<TransformImageResult?, NoError>
    public let cache: (TransformImageResult) -> Void
    public let fetch: (() -> Disposable)?
}

public final class ChatLoomBubbleImages {
    private final class Entry {
        var image: CGImage?
        var placeholder: (text: String, tint: NSColor?)?
        var waiting: NSHashTable<PendingSticker>?
        let identity: ObjectIdentifier?
        var refs = 0
        var lastUse = 0
        var resource: ChatLoomImageResource?
        var complete = false
        lazy var load = MetaDisposable()
        lazy var fetching = MetaDisposable()

        init(image: CGImage?, identity: ObjectIdentifier?) {
            self.image = image
            self.identity = identity
        }

        var bytes: Int { image.map { $0.bytesPerRow * $0.height } ?? 0 }

        func stop() {
            guard resource != nil else { return }
            load.set(nil)
            fetching.set(nil)
        }
    }

    private let prefix = "chatbubble.\(UUID().uuidString)."
    private let limit: Int
    private let idleLimit: Int
    private let idleByteLimit: Int
    private var serial = 0
    private var tick = 0
    private var names: [ObjectIdentifier: String] = [:]
    private var entries: [String: Entry] = [:]
    private var scopes: [[String]] = []
    public private(set) var referenced = 0
    public private(set) var evictions = 0
    public let chrome = ChatLoomDrawnChromeAvatars()
    public init(limit: Int = 256, idleLimit: Int? = nil, idleByteLimit: Int = 32 << 20) {
        self.limit = limit
        self.idleLimit = idleLimit ?? limit / 2
        self.idleByteLimit = idleByteLimit
    }

    deinit {
        for (name, entry) in entries {
            entry.stop()
            if entry.resource != nil { LoomImageNames.unwatch(name) }
        }
    }

    public func admit(_ batch: [CGImage]) -> [String]? {
        var missing = Set<ObjectIdentifier>()
        for image in batch {
            let id = ObjectIdentifier(image)
            if names[id] == nil { missing.insert(id) }
        }
        if entries.count + missing.count > limit {
            let requested = Set(batch.compactMap { image -> String? in
                guard let name = names[ObjectIdentifier(image)], entries[name]?.refs == 0 else { return nil }
                return name
            })
            guard reserve(missing.count, keeping: requested) else { return nil }
        }
        return batch.map { image in
            let id = ObjectIdentifier(image)
            let name: String
            if let existing = names[id] {
                name = existing
            } else {
                serial += 1
                name = prefix + String(serial)
                names[id] = name
                entries[name] = Entry(image: image, identity: id)
            }
            retain(name)
            return name
        }
    }

    public func sticker(_ file: TelegramMediaFile, account: Account, size: CGSize, message: Message? = nil, fallback: String = "", tint: NSColor? = nil) -> String? {
        let scale = System.backingScale
        let messageKey = message.map { ".\($0.id.peerId.toInt64()).\($0.id.namespace).\($0.id.id)" } ?? ""
        var name = "\(prefix)sticker.\(file.fileId.id).\(file.resource.id.stringRepresentation)\(messageKey).\(size.width).\(size.height).\(scale)"
        if !fallback.isEmpty {
            name += ".\(fallback).\(tint.map(ChatLoomTextBubble.color) ?? "")"
        }
        if let index = entries.index(forKey: name) {
            let stored = entries.keys[index]
            retain(stored)
            return stored
        }
        let source: LoomMessageImages.Source
        if let message {
            source = LoomMessageImages.staticSticker(postbox: account.postbox, reference: .message(message: MessageReference(message), media: file), scale: scale)
        } else {
            source = LoomMessageImages.emoji(postbox: account.postbox, file: file, scale: scale)
        }
        let dimensions = source.dimensions.width > 0 && source.dimensions.height > 0 ? source.dimensions : size
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: dimensions.aspectFitted(size),
                                                boundingSize: size, scale: scale)
        let resource = ChatLoomImageResource(signal: source.signal, arguments: arguments, cached: .single(nil), cache: { _ in }, fetch: nil)
        guard request(name: name, resource: resource) else { return nil }
        if !fallback.isEmpty { entries[name]?.placeholder = (fallback, tint) }
        return name
    }

    public func isPendingSticker(_ name: String) -> Bool {
        guard let entry = entries[name] else { return false }
        return entry.placeholder != nil && entry.image == nil
    }

    fileprivate func stickerLayer(_ id: String, size: CGSize) -> LoomHostedLayer? {
        guard id.hasPrefix(prefix), let entry = entries[id], let placeholder = entry.placeholder else { return nil }
        let sticker = PendingSticker(text: placeholder.text, size: size, tint: placeholder.tint)
        if let image = entry.image { sticker.show(image) }
        if !entry.complete {
            if entry.waiting == nil { entry.waiting = NSHashTable.weakObjects() }
            entry.waiting?.add(sticker)
        }
        return sticker
    }

    private final class PendingSticker: LoomHostedLayer {
        let layer: CALayer = SimpleLayer()
        private let label = CATextLayer()
        private let tint: NSColor?

        init(text: String, size: CGSize, tint: NSColor?) {
            self.tint = tint
            let font = NSFont.systemFont(ofSize: max(1, min(size.width, size.height) - 1))
            let line = LoomCoreTextBackend.Label(text, font: font).line
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            label.contentsScale = System.backingScale
            label.frame = CGRect(x: (size.width - width) / 2, y: (size.height - ascent - descent) / 2,
                                 width: ceil(width), height: ceil(ascent + descent))
            label.string = text
            label.font = font
            label.fontSize = font.pointSize
            label.foregroundColor = NSColor.black.cgColor
            layer.masksToBounds = true
            layer.addSublayer(label)
        }

        func show(_ image: CGImage) {
            label.removeFromSuperlayer()
            if let tint {
                let mask = layer.mask ?? SimpleLayer()
                mask.frame = layer.bounds
                mask.contents = image
                layer.mask = mask
                layer.backgroundColor = tint.cgColor
            } else {
                layer.contents = image
            }
        }

        var playsMedia: Bool { false }
        func hosted(in view: NSView?) {}
        func setPlayable(_ playable: Bool) {}
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            layer.mask?.frame = size.bounds
            if label.contentsScale != scale { label.contentsScale = scale }
        }
    }

    @discardableResult
    public func request(name: String, resource: ChatLoomImageResource) -> Bool {
        if let entry = entries[name] {
            if entry.resource == nil, entry.identity == nil { entry.resource = resource }
            retain(name)
            return true
        }
        guard reserve(1) else { return false }
        let entry = Entry(image: nil, identity: nil)
        entry.resource = resource
        entries[name] = entry
        LoomImageNames.watch(name)
        var cached: TransformImageResult?
        _ = resource.cached.start(next: { cached = $0 })
        if let result = cached, let image = result.image {
            entry.image = image
            entry.complete = result.highQuality
        }
        retain(name)
        return true
    }

    public func release(_ name: String) {
        if releaseReference(name) { trimIdle() }
    }

    private func releaseReference(_ name: String) -> Bool {
        guard let entry = entries[name] else {
            cardImages?.release(name)
            return false
        }
        guard entry.refs > 0 else { return false }
        entry.refs -= 1
        guard entry.refs == 0 else { return false }
        referenced -= 1
        tick += 1
        entry.lastUse = tick
        entry.stop()
        return true
    }

    public func release(_ batch: [String]) {
        var released = false
        for name in batch where releaseReference(name) { released = true }
        if released { trimIdle() }
    }

    public func beginScope() {
        scopes.append([])
    }

    public func endScope() -> [String] {
        scopes.popLast() ?? []
    }

    private var cardImages: ChatLoomBubbleImages?

    func artwork(_ image: CGImage) -> String? {
        if cardImages == nil { cardImages = ChatLoomBubbleImages(limit: .max, idleLimit: 64) }
        guard let name = cardImages?.admit([image])?.first else { return nil }
        if !scopes.isEmpty { scopes[scopes.count - 1].append(name) }
        return name
    }

    public func image(_ name: String) -> CGImage? {
        entries[name]?.image ?? cardImages?.entries[name]?.image
    }

    public func isReferenced(_ name: String) -> Bool {
        (entries[name]?.refs ?? cardImages?.entries[name]?.refs ?? 0) > 0
    }

    public var count: Int { entries.count }

    private func retain(_ name: String) {
        guard let entry = entries[name] else { return }
        if !scopes.isEmpty { scopes[scopes.count - 1].append(name) }
        entry.refs += 1
        guard entry.refs == 1 else { return }
        referenced += 1
        start(name, entry)
    }

    private func start(_ name: String, _ entry: Entry) {
        guard let resource = entry.resource else { return }
        if let fetch = resource.fetch { entry.fetching.set(fetch()) }
        guard !entry.complete else { return }
        let arguments = resource.arguments
        let signal = resource.signal |> mapToSignal { data -> Signal<TransformImageResult?, NoError> in
            ChatLoomBubbleImages.render(data, arguments: arguments)
        } |> deliverOnMainQueue
        entry.load.set(signal.start(next: { [weak self, weak entry] result in
            guard let self, let entry, self.entries[name] === entry, entry.refs > 0, let result, let image = result.image else { return }
            entry.image = image
            entry.complete = result.highQuality
            entry.waiting?.allObjects.forEach { $0.show(image) }
            if entry.complete { entry.waiting = nil }
            resource.cache(result)
            LoomImageNames.invalidate([name])
        }))
    }

    private func reserve(_ count: Int, keeping requested: Set<String> = []) -> Bool {
        guard count > 0 else { return true }
        guard count <= limit - referenced - requested.count else { return false }
        while entries.count + count > limit, let victim = oldestIdle(excluding: requested) { evict(victim) }
        return entries.count + count <= limit
    }

    private func trimIdle() {
        var idle = entries.count - referenced
        var bytes = idle > 0 ? entries.values.reduce(0) { $1.refs == 0 && $1.resource != nil ? $0 + $1.bytes : $0 } : 0
        while idle > idleLimit || bytes > idleByteLimit, let victim = oldestIdle() {
            if let entry = entries[victim], entry.resource != nil { bytes -= entry.bytes }
            evict(victim)
            idle -= 1
        }
    }

    private func oldestIdle(excluding requested: Set<String> = []) -> String? {
        var best: (String, Int)?
        for (name, entry) in entries where entry.refs == 0 && !requested.contains(name) {
            if best == nil || entry.lastUse < best!.1 { best = (name, entry.lastUse) }
        }
        return best?.0
    }

    private func evict(_ name: String) {
        guard let entry = entries.removeValue(forKey: name) else { return }
        evictions += 1
        entry.stop()
        if let identity = entry.identity, names[identity] == name { names[identity] = nil }
        if entry.resource != nil {
            LoomImageNames.unwatch(name)
        } else {
            LoomImageNames.forget([name])
        }
    }

    public static func render(_ data: ImageDataTransformation, arguments: TransformImageArguments) -> Signal<TransformImageResult?, NoError> {
        render(data, arguments: arguments, schedule: LoomImagePipeline.background)
    }

    static func render(_ data: ImageDataTransformation, arguments: TransformImageArguments,
                       schedule: @escaping (@escaping () -> Void) -> Void) -> Signal<TransformImageResult?, NoError> {
        Signal { subscriber in
            let cancelled = Atomic(value: false)
            let draw = {
                schedule {
                    guard !cancelled.with({ $0 }) else { return }
                    let context = data.execute(arguments, data.data)
                    subscriber.putNext(context.map { TransformImageResult($0.displayImage(content: true), $0.isHighQuality) })
                    subscriber.putCompletion()
                }
            }
            if let prepare = data.prepare {
                prepare(arguments, data.data, draw)
            } else {
                draw()
            }
            return ActionDisposable {
                _ = cancelled.swap(true)
            }
        }
    }
}

public enum ChatLoomOutgoingFill {
    case stretch
    case viewport(String)
    case flat(String)

    public static func resolve(outgoing: Bool, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> Self? {
        guard outgoing, presentation.colors.bubbleBackground_outgoing.count > 1 else { return .stretch }
        let gradient = interaction.getGradientOffsetRect()
        if gradient.size == .zero {
            guard let components = presentation.colors.blendedOutgoingColors.usingColorSpace(.sRGB)?.cgColor.components, components.count == 4 else { return nil }
            let rgba = components.reduce(UInt32.zero) { ($0 << 8) | UInt32((Float(min(1, max(0, $1))) * 255).rounded()) }
            return .flat(String(format: "#%08x", rgba))
        }
        guard gradient.width.isFinite, gradient.height.isFinite, gradient.width > 0, gradient.height > 0 else { return nil }
        return .viewport(ChatLoomTextBubble.viewportFill(width: gradient.width, height: gradient.height))
    }

    public var mode: String {
        switch self {
        case .stretch: return ChatLoomTextBubble.stretchFill
        case let .viewport(mode), let .flat(mode): return mode
        }
    }

    public var isGradient: Bool {
        if case .viewport = self { return true }
        return false
    }
}

public struct ChatLoomBubbleBackdrop {
    public let frame: CGRect
    public let images: (fill: CGImage, mask: CGImage)?
    public let slice: String
    public let assetScale: CGFloat
    public var maskName: String? = nil
    public var outgoing = false

    public static func list(width: CGFloat, height: CGFloat) -> Self? {
        guard width.isFinite, width > 0 else { return nil }
        return Self(listFrame: CGRect(x: 0, y: 0, width: width, height: max(1, height)))
    }

    private init(listFrame: CGRect) {
        frame = listFrame
        images = nil
        slice = "stretch"
        assetScale = 1
    }

    public static func make(mask: CGImage, insets: NSEdgeInsets, frame: CGRect, incoming: Bool, presentation: TelegramPresentationTheme) -> Self? {
        let assetScale = System.backingScale
        guard let pixels = LoomRuntimeLimits.bitmap(width: insets.left + insets.right + 1, height: insets.top + insets.bottom + 1, scale: assetScale),
              mask.width == pixels.width, mask.height == pixels.height else { return nil }
        guard frame.minX.isFinite, frame.minY.isFinite, frame.maxX.isFinite, frame.maxY.isFinite,
              frame.width > 0, frame.height > 0 else { return nil }
        let fill = incoming ? presentation.icons[.chatGradientBubble_incoming] : presentation.icons[.chatGradientBubble_outgoing]
        var backdrop = Self(frame: frame, fill: fill, mask: mask, slice: "slice \(insets.top) \(insets.left) \(insets.bottom) \(insets.right)", assetScale: assetScale)
        backdrop.outgoing = !incoming
        return backdrop
    }

    public init(
        frame: CGRect,
        fill: CGImage,
        mask: CGImage,
        slice: String,
        assetScale: CGFloat,
        maskName: String? = nil
    ) {
        self.frame = frame
        self.images = (fill, mask)
        self.slice = slice
        self.assetScale = assetScale
        self.maskName = maskName
    }
}

public struct ChatLoomBubbleFamilies: ChatLoomNamedOptions, Hashable {
    public let rawValue: Int

    public static let gradient = ChatLoomBubbleFamilies(rawValue: 1 << 0)
    public static let links = ChatLoomBubbleFamilies(rawValue: 1 << 1)
    public static let entities = ChatLoomBubbleFamilies(rawValue: 1 << 2)
    public static let groups = ChatLoomBubbleFamilies(rawValue: 1 << 3)
    public static let headers = ChatLoomBubbleFamilies(rawValue: 1 << 4)
    public static let reactions = ChatLoomBubbleFamilies(rawValue: 1 << 5)
    public static let status = ChatLoomBubbleFamilies(rawValue: 1 << 6)
    public static let richText = ChatLoomBubbleFamilies(rawValue: 1 << 24)
    public static let visual = ChatLoomBubbleFamilies(rawValue: 1 << 12)
    public static let files = ChatLoomBubbleFamilies(rawValue: 1 << 20)
    public static let music = ChatLoomBubbleFamilies(rawValue: 1 << 21)
    public static let voice = ChatLoomBubbleFamilies(rawValue: 1 << 22)
    public static let roundVideo = ChatLoomBubbleFamilies(rawValue: 1 << 23)
    public static let stickers = ChatLoomBubbleFamilies(rawValue: 1 << 16)
    public static let dice = ChatLoomBubbleFamilies(rawValue: 1 << 17)
    public static let bigEmoji = ChatLoomBubbleFamilies(rawValue: 1 << 18)
    public static let all: ChatLoomBubbleFamilies = [.gradient, .links, .entities, .groups, .headers, .reactions, .status, .richText, .chrome, .service, .visual,
                                                     .files, .music, .voice, .roundVideo, .stickers, .dice, .bigEmoji, .rich, .cards]

    public static let names: [(String, ChatLoomBubbleFamilies)] = [
        ("gradient", .gradient), ("links", .links), ("entities", .entities), ("groups", .groups),
        ("headers", .headers), ("reactions", .reactions), ("status", .status), ("richtext", .richText), ("service", .service), ("visual", .visual),
        ("files", .files), ("music", .music), ("voice", .voice), ("round", .roundVideo),
        ("stickers", .stickers), ("dice", .dice), ("bigEmoji", .bigEmoji),
        ("serviceCards", .serviceCards), ("callRows", .callRows), ("activityRows", .activityRows), ("emptyPeer", .emptyPeer), ("all", .all)
    ] + chromeNames + richNames

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let configured: ChatLoomBubbleFamilies = ProcessInfo.processInfo.environment["TG_LOOM_CHAT_BUBBLE_FAMILIES"]
        .map(ChatLoomBubbleFamilies.init(list:)) ?? .all
}

public struct ChatLoomReplyBar: Equatable {
    public let frame: CGRect
    public let main: String
    public let secondary: String?
    public let tertiary: String?
    public let monochrome: Bool

    public init?(colors: PeerNameColors.Colors, frame: CGRect) {
        guard frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite,
              frame.width > 0, frame.height > 0, frame.height <= 4096 else { return nil }
        self.init(colors: colors, placed: frame)
    }

    public init(colors: PeerNameColors.Colors) {
        self.init(colors: colors, placed: .zero)
    }

    private init(colors: PeerNameColors.Colors, placed frame: CGRect) {
        self.frame = frame
        self.main = ChatLoomTextBubble.color(colors.main)
        self.secondary = colors.secondary.map { ChatLoomTextBubble.color($0) }
        self.tertiary = colors.tertiary.map { ChatLoomTextBubble.color($0) }
        self.monochrome = colors.secondary?.alphaComponent == 0.2
    }

    private static let shape = LoomShape.of(sorted: ["c", "h", "k", "mono", "t", "w", "x", "y"])

    public var value: Value {
        .record(LoomRecord(shape: Self.shape, values: [
            .string(main), .double(Double(frame.height)), secondary.map { .string($0) } ?? .null, .bool(monochrome),
            tertiary.map { .string($0) } ?? .null, .double(Double(frame.width)), .double(Double(frame.minX)), .double(Double(frame.minY))
        ]))
    }
}

public struct ChatLoomTextBubble {
    public struct Text {
        public let layout: ChatDrawnSelectableText
        public let drawingSize: CGSize
        public let origin: CGPoint
        public var fold: ChatLoomDrawnTextFold?
        public var smooth = false

        public init(_ layout: ChatDrawnSelectableText, drawingSize: CGSize, origin: CGPoint, fold: ChatLoomDrawnTextFold? = nil, smooth: Bool = false) {
            self.layout = layout
            self.drawingSize = drawingSize
            self.origin = origin
            self.fold = fold
            self.smooth = smooth
        }

        var richDrawingEntry: ChatLoomDrawnRichTextHost.Entry? { (layout as? ChatHostSelectableText)?.richDrawingEntry }
        public var hosted: ChatHostSelectableText? { richDrawingEntry == nil ? layout as? ChatHostSelectableText : nil }

        private static let smoothFlags = Value.record(LoomRecord(["sm": .bool(true)]))

        public var flags: Value {
            if let record = fold?.record, record != .null { return record }
            return smooth ? Self.smoothFlags : .null
        }
    }

    public struct Check: Equatable {
        public let image: CGImage
        public let frame: CGRect
        public let flipY: Bool

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.image === rhs.image && lhs.frame == rhs.frame && lhs.flipY == rhs.flipY
        }

        public init(image: CGImage, frame: CGRect, flipY: Bool = false) {
            self.image = image
            self.frame = frame
            self.flipY = flipY
        }
    }

    public struct Box: Equatable {
        public let frame: CGRect
        public let color: NSColor
        public let radius: CGFloat
        public let bar: ChatLoomReplyBar?

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.frame == rhs.frame && lhs.color.isEqual(rhs.color) && lhs.radius == rhs.radius && lhs.bar == rhs.bar
        }

        public init(
            frame: CGRect,
            color: NSColor,
            radius: CGFloat,
            bar: ChatLoomReplyBar? = nil
        ) {
            self.frame = frame
            self.color = color
            self.radius = radius
            self.bar = bar
        }
    }

    public struct Part {
        public let suffix: String
        public let text: Text
        public var morph = false
        public var updatesImmediately = false

        public init(
            suffix: String,
            text: Text,
            morph: Bool = false,
            updatesImmediately: Bool = false
        ) {
            self.suffix = suffix
            self.text = text
            self.morph = morph
            self.updatesImmediately = updatesImmediately
        }
    }

    public enum Region: String {
        case senderName
        case adminBadge
        case forwardName
        case reply
        case replyInfo
        case reactions
        case spoiler
        case quoteExpand
        case codeCopy
        case avatar, inlineAvatar, forwardPhoto, status, verification, effect, sending, failed, psa, share, comments, commentsOverlay, via, boost, guestBadge, topic, factCheck
        case media
        case caption
    }

    public struct Extras {
        public var parts: [Part] = []
        public var marks: [Check] = []
        public var boxes: [Box] = []
        public var regions: [(region: Region, frame: CGRect)] = []
        public var textRuns: [ChatLoomDrawnTextRun] = []
        public var texts: [ChatLoomDrawnText] = []
        public var rich: [ChatLoomDrawnElement] = []
        public var anchors: [(id: String, frame: CGRect)] = []
        public var media: [(source: String, frame: CGRect)] = []
        public var shimmer: Check?
        public var appUpdate: Value?

        func decorationValues(names: [String], markStart: Int) -> (marks: [Value], boxes: [Value]) {
            let markValues = marks.enumerated().map { index, mark in
                ChatLoomDrawnRecord.mark(names[markStart + index], frame: mark.frame)
            }
            let boxValues = boxes.map { box in
                ChatLoomDrawnRecord.box(frame: box.frame, color: box.color, radius: box.radius, bar: box.bar)
            }
            return (markValues, boxValues)
        }

        public init() {}
    }

    public struct Link {
        public let value: Any
        public let range: NSRange
        public let layout: ChatDrawnSelectableText
    }

    public let backdrop: ChatLoomBubbleBackdrop
    public var frame: CGRect { backdrop.frame }
    public var slice: String { backdrop.slice }
    public var assetScale: CGFloat { backdrop.assetScale }
    public let body: Text
    public let time: Text?
    public let edit: Text?
    public let state: Check?
    public let read: Check?
    public var fillMode: String = ChatLoomTextBubble.stretchFill
    public var extras = Extras()
    public var families: ChatLoomBubbleFamilies = []
    public var chrome: ChatLoomDrawnRowChrome?
    public var isList = false
    public var hidesBody = false

    public static let stretchFill = "stretch"
    public static let gradientOverhang: CGFloat = 30

    public static func viewportFill(width: CGFloat, height: CGFloat) -> String {
        "viewport 0 \(Double(-gradientOverhang)) \(Double(width)) \(Double(height + gradientOverhang * 2))"
    }

    public enum AttributeKeys {
        public static let base = Set([.font, .foregroundColor, .paragraphStyle, SpokenText.spokenTextAttribute].map(\.rawValue))
        public static let links = Set([ChatTextSpans.linkKey])
        public static let entities = Set([
            .strikethroughStyle, .underlineStyle, TextInputAttributes.bold, TextInputAttributes.italic, TextInputAttributes.monospace,
            TextInputAttributes.strikethrough, TextInputAttributes.underline, TextInputAttributes.textMention, TextInputAttributes.textUrl,
            TextInputAttributes.formattedDate
        ].map(\.rawValue))

        static let prepared = vouched([.links, .entities, .richText]).union([kCTRunDelegateAttributeName as String])

        static func family(_ name: String) -> ChatLoomBubbleFamilies? {
            if links.contains(name) { return .links }
            if entities.contains(name) { return .entities }
            return ChatLoomDrawnHostText.keys.contains(name) ? .richText : nil
        }

        public static func vouched(_ families: ChatLoomBubbleFamilies) -> Set<String> {
            var keys: Set<String> = []
            if families.contains(.links) { keys.formUnion(links) }
            if families.contains(.entities) { keys.formUnion(entities) }
            if families.contains(.richText) { keys.formUnion(ChatLoomDrawnHostText.keys) }
            return keys
        }
    }

    public static func textFamilies(_ text: ChatDrawnSelectableText) -> ChatLoomBubbleFamilies? {
        switch ChatDrawnTextKind(text) {
        case let .label(label):
            let used = richTextFamilies(label.value)
            return label.hasCutout || label.isBigEmoji ? used.union(.richText) : used
        case let .hosted(hosted): return hosted.preparedText?.families ?? attributeFamilies(text.value)
        }
    }

    private static func attributeFamilies(_ value: ChatTextValue) -> ChatLoomBubbleFamilies? {
        var used: ChatLoomBubbleFamilies = []
        for key in value.markKeys where !AttributeKeys.base.contains(key) {
            guard let family = AttributeKeys.family(key), family != .richText else { return nil }
            used.insert(family)
        }
        return used
    }

    static func richTextFamilies(_ value: ChatTextValue) -> ChatLoomBubbleFamilies {
        value.markKeys.reduce(into: ChatLoomBubbleFamilies()) { used, key in
            if !AttributeKeys.base.contains(key), let family = AttributeKeys.family(key) { used.insert(family) }
        }
    }

    public static func links(_ layout: ChatDrawnSelectableText, prefix: String) -> (ranges: [(range: NSRange, target: String)], values: [String: Link]) {
        var ranges: [(range: NSRange, target: String)] = []
        var values: [String: Link] = [:]
        for (range, value) in layout.value.linkRuns where range.length > 0 {
            let target = "\(prefix)#\(ranges.count)"
            ranges.append((range, target))
            values[target] = Link(value: value, range: range, layout: layout)
        }
        return (ranges, values)
    }

    static func hostLayout(for text: Text, id: String, palette: Int, families: ChatLoomBubbleFamilies,
                           fold: ChatLoomDrawnTextFold? = nil, fileAction: Bool = false, links: inout [String: Link]) -> LoomHostTextLayout? {
        let table = fileAction || families.contains(.links) ? Self.links(text.layout, prefix: id) : (ranges: [], values: [:])
        guard let layout = Self.hostLayout(text.layout, drawingSize: text.drawingSize, paletteIdentity: palette,
                                           links: table.ranges, fold: fold) else { return nil }
        if !fileAction { links.merge(table.values) { current, _ in current } }
        return layout
    }

    public static func hostParts(_ parts: [Part], prefix: String, palette: Int, families: ChatLoomBubbleFamilies,
                                 links: inout [String: Link]) -> [(id: String, layout: LoomHostTextLayout)]? {
        let batch = parts.compactMap { part -> (id: String, layout: LoomHostTextLayout)? in
            let id = "\(prefix).\(part.suffix)"
            guard let layout = hostLayout(for: part.text, id: id, palette: palette, families: families,
                                          fold: part.text.fold, links: &links) else { return nil }
            return (id: id, layout: layout)
        }
        return batch.count == parts.count ? batch : nil
    }

    @inline(__always)
    public static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    public static func color(_ color: NSColor) -> String {
        color.loomHex(in: .sRGB, uppercase: false) ?? color.loomDeviceRGBHex(uppercase: false, fallback: "text")
    }

    private static var hiddenBody: Text {
        let layout = ChatLoomDrawnRichTextReveal.blank() as ChatDrawnSelectableText? ?? TelegramTextLayout(LoomCoreTextBackend.Label.empty)
        return Text(layout, drawingSize: CGSize(width: 1, height: 1), origin: .zero)
    }

    public init(backdrop: ChatLoomBubbleBackdrop, body: Text?, time: Text?, edit: Text?, state: Check?, read: Check?,
                stamp: CGRect, fillMode: String, extras: Extras, families: ChatLoomBubbleFamilies, chrome: ChatLoomDrawnRowChrome,
                isList: Bool, hidesBody: Bool) {
        var content = extras
        content.texts = Self.drawnTexts(body: body, time: time, stamp: stamp, parts: extras.parts, richTexts: extras.texts, chrome: chrome)
        self.init(backdrop: backdrop, body: body ?? Self.hiddenBody, time: time, edit: edit, state: state, read: read,
                  fillMode: fillMode, extras: content, families: families, chrome: chrome.isEmpty ? nil : chrome, isList: isList)
        self.hidesBody = hidesBody || body == nil
    }

    private static let shape = LoomShape.of(sorted: [
        "assetScale", "boxes", "chrome", "direct", "dx", "dy", "edit", "ex", "ey", "fill", "fm", "h", "list", "marks", "mask", "media", "out", "parts",
        "read", "rh", "rw", "rx", "ry", "sh", "slice", "state", "sw", "sx", "sy", "text", "tf", "time", "tx", "ty", "w", "x", "y"
    ])
    private static let partShape = LoomShape.of(sorted: ["f", "s", "x", "y"])
    private static let morphFlagsShape = LoomShape.of(sorted: ["mf"])
    private static let shimmerShape = LoomShape.of(sorted: ["c", "h", "i", "n", "sh", "w", "x", "y"])

    public struct Registration {
        public let id: String
        public let gen: UInt64

        public func isValid(in registry: LoomHostText, palette: Int) -> Bool {
            guard let entry = registry.entry(id) else { return false }
            return entry.generation == gen && entry.layout.supported && entry.layout.paletteIdentity == palette
        }
    }

    public struct Registered {
        public var value: Value
        public var registrations: [Registration]
        public var cost: Int
        public var links: [String: Link] = [:]
        public var regions: [(region: Region, frame: CGRect)] = []
        public var families: ChatLoomBubbleFamilies = []
        public var textRuns: [ChatLoomDrawnTextRun] = []
        public var texts: [ChatLoomDrawnText] = []
        public var anchors: [(id: String, frame: CGRect)] = []

        public func isValid(in registry: LoomHostText, palette: Int) -> Bool {
            registrations.allSatisfy { $0.isValid(in: registry, palette: palette) }
        }

        public init(
            value: Value,
            registrations: [Registration],
            cost: Int,
            links: [String: Link] = [:],
            regions: [(region: Region, frame: CGRect)] = [],
            families: ChatLoomBubbleFamilies = []
        ) {
            self.value = value
            self.registrations = registrations
            self.cost = cost
            self.links = links
            self.regions = regions
            self.families = families
        }
    }

    public enum Admission {
        case unsupported
        case textRejected
        case generationRejected
        case imagesRejected
        case registered(Registered)
    }

    fileprivate func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages, shape: ChatLoomBubbleShape,
                           remainingEntries: Int, remainingCost: Int, previous: Value?,
                           observeAdmission: ((Int) -> Void)?) -> Admission {
        var parts = [("t", body)]
        if let time { parts.append(("d", time)) }
        let editIndex = parts.count
        if let edit { parts.append(("e", edit)) }
        let partStart = parts.count
        parts += extras.parts.map { ($0.suffix, $0.text) }
        var links: [String: Link] = [:]
        guard parts.count <= remainingEntries else { return .textRejected }
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        batch.reserveCapacity(parts.count)
        for (part, text) in parts {
            let id = "\(prefix).\(part)"
            if let prebuilt = ChatLoomDrawnRichTextHost.prebuilt(text.layout, id: id, palette: palette) {
                links.merge(prebuilt.links) { current, _ in current }
                batch.append((id, prebuilt.layout))
                continue
            }
            guard let layout = Self.hostLayout(for: text, id: id, palette: palette, families: families,
                                                        fold: text.fold, links: &links) else { return .unsupported }
            batch.append((id, layout))
        }
        return ChatLoomAdmittedTexts.withAdmission(batch, in: registry, remainingEntries: remainingEntries,
                                                    remainingCost: remainingCost, observeAdmission: observeAdmission) { admitted in
            var pictures: [CGImage] = []
            if !isList {
                guard let pair = backdrop.images else { return .unsupported }
                pictures = [pair.fill, pair.mask]
            }
            let stateIndex = state.map { pictures.place($0.image) }
            let readIndex = read.map { pictures.place($0.image) }
            let markStart = pictures.count
            pictures += extras.marks.map(\.image)
            let richStart = pictures.count
            pictures += extras.rich.flatMap(\.images)
            guard let names = images.admit(pictures) else { return .imagesRejected }
            guard let attachedChrome = ChatLoomDrawnRowChrome.admitAttachment(chrome, key: key, prefix: prefix, palette: palette,
                                                                             images: images, body: admitted, links: &links) else { return .unsupported }

            guard let spans = admitted.makeSpans() else { return .generationRejected }
            let stateFrame = state?.frame ?? .zero
            let readFrame = read?.frame ?? .zero
            func partValue(_ text: Text, flags: Value, spans: Value) -> Value {
                .record(LoomRecord(shape: Self.partShape, values: [
                    flags, spans, ChatLoomDrawnRecord.number(text.origin.x), ChatLoomDrawnRecord.number(text.origin.y)
                ]))
            }
            var blockValues: [Value] = []
            if !hidesBody, body.fold?.blockID != nil {
                blockValues.append(partValue(body, flags: body.flags, spans: spans[0]))
            }
            let partValues = extras.parts.enumerated().compactMap { index, part -> Value? in
                guard !part.suffix.hasPrefix("~") else { return nil }
                if part.text.fold?.blockID != nil {
                    blockValues.append(partValue(part.text, flags: part.text.flags, spans: spans[partStart + index]))
                    return nil
                }
                let morph = part.morph || part.suffix == "ptv" || part.suffix == "pa"
                let flags: Value
                if part.updatesImmediately {
                    flags = .record(LoomRecord(["immediate": .bool(true)]))
                } else if morph {
                    flags = .record(LoomRecord(shape: Self.morphFlagsShape, values: [.string(part.suffix)]))
                } else {
                    flags = part.text.flags
                }
                return partValue(part.text, flags: flags, spans: spans[partStart + index])
            }
            let (markValues, boxValues) = extras.decorationValues(names: names, markStart: markStart)
            let placedValues: [Value] = extras.media.map { placed in
                ChatLoomDrawnRecord.media(placed.source, frame: placed.frame)
            }
            var record = LoomRecord(shape: Self.shape, values: [
                ChatLoomDrawnRecord.number(assetScale), .list(boxValues), attachedChrome.value, .bool(shape == .direct),
                ChatLoomDrawnRecord.number(time?.origin.x ?? 0), ChatLoomDrawnRecord.number(time?.origin.y ?? 0),
                edit == nil ? .null : spans[editIndex], ChatLoomDrawnRecord.number(edit?.origin.x ?? 0), ChatLoomDrawnRecord.number(edit?.origin.y ?? 0),
                isList ? .null : .string(names[0]), .string(fillMode), ChatLoomDrawnRecord.number(frame.height), .bool(isList), .list(markValues),
                isList ? .null : .string(backdrop.maskName ?? names[1]), .list(placedValues), .bool(backdrop.outgoing), .list(partValues),
                readIndex.map { .string(names[$0]) } ?? .null,
                ChatLoomDrawnRecord.number(readFrame.height), ChatLoomDrawnRecord.number(readFrame.width),
                ChatLoomDrawnRecord.number(readFrame.minX), ChatLoomDrawnRecord.number(readFrame.minY),
                ChatLoomDrawnRecord.number(stateFrame.height), .string(slice), stateIndex.map { .string(names[$0]) } ?? .null,
                ChatLoomDrawnRecord.number(stateFrame.width), ChatLoomDrawnRecord.number(stateFrame.minX), ChatLoomDrawnRecord.number(stateFrame.minY),
                spans[0], body.flags, time == nil ? .list([]) : spans[1], ChatLoomDrawnRecord.number(body.origin.x),
                ChatLoomDrawnRecord.number(body.origin.y), ChatLoomDrawnRecord.number(frame.width),
                ChatLoomDrawnRecord.number(frame.minX), ChatLoomDrawnRecord.number(frame.minY)
            ])
            if case let .record(old)? = previous {
                record["previousChecks"] = .record(["state": .bool(old["state"]?.isTruthy == true), "read": .bool(old["read"]?.isTruthy == true)])
            }
            if !extras.rich.isEmpty {
                let richLayers = ChatLoomDrawnElement.layers(extras.rich, names: names[richStart...], key: key)
                record["x5"] = richLayers.under
                record["x6"] = richLayers.over
            }
            if let shimmer = extras.shimmer, let image = images.admit([shimmer.image])?.first {
                let frame = shimmer.frame
                record["shimmer"] = .record(LoomRecord(shape: Self.shimmerShape, values: [
                    ChatLoomDrawnRecord.color(ChatLoomDrawnPoll.shimmerBase), ChatLoomDrawnRecord.number(frame.height),
                    .string("textShimmer"), .string(image), ChatLoomDrawnRecord.color(ChatLoomDrawnPoll.shimmerShine),
                    ChatLoomDrawnRecord.number(frame.width), ChatLoomDrawnRecord.number(frame.minX), ChatLoomDrawnRecord.number(frame.minY)
                ]))
            }
            if let appUpdate = extras.appUpdate { record["au"] = appUpdate }
            if hidesBody { record["hb"] = .bool(true) }
            if !blockValues.isEmpty { record["blocks"] = .list(blockValues) }
            if extras.parts.contains(where: { $0.suffix.hasPrefix("~") }) { record["x5t"] = .list(extras.parts.indices.map { spans[partStart + $0] }) }
            var registered = admitted.registered(.record(record), chrome: attachedChrome, links: links, regions: extras.regions, families: families)
            registered.textRuns = extras.textRuns
            registered.texts = extras.texts
            registered.anchors = extras.anchors
            return .registered(registered)
        }
    }

    public init(
        backdrop: ChatLoomBubbleBackdrop,
        body: Text,
        time: Text?,
        edit: Text?,
        state: Check?,
        read: Check?,
        fillMode: String = ChatLoomTextBubble.stretchFill,
        extras: Extras = Extras(),
        families: ChatLoomBubbleFamilies = [],
        chrome: ChatLoomDrawnRowChrome? = nil,
        isList: Bool = false
    ) {
        self.backdrop = backdrop
        self.body = body
        self.time = time
        self.edit = edit
        self.state = state
        self.read = read
        self.fillMode = fillMode
        self.extras = extras
        self.families = families
        self.chrome = chrome
        self.isList = isList || backdrop.images == nil
    }
}

public final class ChatLoomDrawnRows: LoomRowDataSource {
    public static let candidateLimit = 512
    public static let entryLimit = candidateLimit * 2 * 3
    public static let costLimit = 8 * 1024 * 1024

    public struct Options {
        public var entryLimit = ChatLoomDrawnRows.entryLimit
        public var costLimit = ChatLoomDrawnRows.costLimit
        public var imageLimit = 256
        public var measures = false
        public var showsHostedBackdrops = false
        public var families = ChatLoomBubbleFamilies.configured

        public init(entryLimit: Int = ChatLoomDrawnRows.entryLimit, costLimit: Int = ChatLoomDrawnRows.costLimit, imageLimit: Int = 256, measures: Bool = false, showsHostedBackdrops: Bool = false, families: ChatLoomBubbleFamilies = ChatLoomBubbleFamilies.configured) {
            self.entryLimit = entryLimit
            self.costLimit = costLimit
            self.imageLimit = imageLimit
            self.measures = measures
            self.showsHostedBackdrops = showsHostedBackdrops
            self.families = families
        }
    }

    public enum Candidate {
        case hosted
        case staleWidth
        case bubble(ChatLoomTextBubble)
        case service(ChatLoomDrawnService)
        case unsupportedWarning(any ChatDrawnUnsupportedWarningArtwork)
        case visual(ChatLoomVisualBubble)
        case audio(ChatLoomDrawnAudio)
        case sticker(ChatLoomDrawnSticker)
        case card(ChatLoomDrawnCard)
    }

    private enum Decision {
        case hosted
        case staleWidth
        case capacityRejected
        case drawn(ChatLoomTextBubble.Registered)

        var registration: ChatLoomTextBubble.Registered? {
            if case let .drawn(row) = self { return row }
            return nil
        }

        var value: Value {
            registration?.value ?? .null
        }

    }

    private struct Presentation: Hashable {
        let key: Int
        let revision: Int
    }

    private struct Lease {
        let presentation: Presentation
        let decision: Decision
        var images: [String] = []
    }

    public let scope = "chathistory-\(UUID().uuidString)"
    public let registry: LoomHostText
    public let images: ChatLoomBubbleImages
    public let inlineEmoji = ChatLoomDrawnInlineEmoji()
    public let committedEntryLimit: Int
    public let committedCostLimit: Int
    public let textOffset: CGFloat
    public let shape: ChatLoomBubbleShape
    public let showsHostedBackdrops: Bool
    public let families: ChatLoomBubbleFamilies
    public var rowItem: ((Int) -> HostedRowItem?)?
    public lazy var visual = ChatLoomVisualStore(owner: self)
    var serviceAssets: ChatLoomDrawnServiceAssets?
    public var floatingServices: Set<ObjectIdentifier> = []
    public lazy var cardState = ChatLoomDrawnCardState()
    public var actionsStateStorage: AnyObject?
    public let stickerPlayers = NSMapTable<NSNumber, AnyObject>.strongToWeakObjects()

    public func stickerPlayer(for key: Int) -> (any ChatDrawnStickerPlayer)? {
        stickerPlayers.object(forKey: NSNumber(value: key)) as? any ChatDrawnStickerPlayer
    }
    private let measures: Bool
    private var leases: [ObjectIdentifier: Lease] = [:]
    private var current: [Int: ObjectIdentifier] = [:]
    private var replacing: [Presentation: Lease] = [:]
    private var rejected: Set<Int> = []
    private var stale: Set<Int> = []
    private var committedEntries = 0
    private var committedCost = 0
    private var nextRegistration = 0
    private var verification: (Presentation, Value)?
    public private(set) var availability = 0
    public var capacityAvailable: (() -> Void)?
    public private(set) var starts: [Int: Int] = [:]
    public private(set) var attempts: [Int: Int] = [:]
    public private(set) var stagedAttempts = 0
    public private(set) var retiredIDs = 0
    public private(set) var admissions = 0
    public private(set) var peakCount = 0
    public private(set) var peakCost = 0
    public private(set) var textRejects = 0
    public private(set) var generationRejects = 0
    public private(set) var imageRejects = 0
    public private(set) var familyRejects = 0
    public private(set) var unsupportedRejects = 0
    public var realizedCount: Int { current.count }
    public var realizedKeys: Set<Int> { Set(current.keys) }
    public var realizedKeyView: Dictionary<Int, ObjectIdentifier>.Keys { current.keys }
    public var staleKeys: Set<Int> { stale }
    public var capacityRejectedKeys: Set<Int> { rejected }
    public var registered: [Int: ChatLoomTextBubble.Registered] {
        current.compactMapValues { leases[$0]?.decision.registration }
    }

    public var familyReport: String {
        var counts: [String: Int] = [:]
        for (_, row) in registered {
            for (name, family) in ChatLoomBubbleFamilies.names where family != .all && row.families.contains(family) {
                counts[name, default: 0] += 1
            }
        }
        return counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }.joined(separator: ",")
    }

    public var report: String {
        "scope=\(scope) realized=\(realizedCount) starts=\(starts.values.reduce(0, +)) attempts=\(attempts.values.reduce(0, +)) stagedAttempts=\(stagedAttempts) admissions=\(admissions) retiredIDs=\(retiredIDs) registry=\(registry.count) cost=\(registry.cost) peakRegistry=\(peakCount) peakCost=\(peakCost) textRejects=\(textRejects) generationRejects=\(generationRejects) imageRejects=\(imageRejects) familyRejects=\(familyRejects) unsupportedRejects=\(unsupportedRejects) families=\(families.list) drawnFamilies=[\(familyReport)] imageSlots=\(images.count) committedEntryLimit=\(committedEntryLimit) committedCostLimit=\(committedCostLimit)"
    }

    public init(textOffset: CGFloat, shape: ChatLoomBubbleShape = .masked, options: Options = .init()) {
        self.textOffset = textOffset
        self.shape = shape
        self.showsHostedBackdrops = options.showsHostedBackdrops
        self.families = options.families
        self.measures = options.measures
        let entryLimit = max(0, min(options.entryLimit, Self.entryLimit))
        let costLimit = max(0, min(options.costLimit, Self.costLimit))
        self.registry = LoomHostText(limit: entryLimit, costLimit: costLimit, keepsTextForRegistration: true)
        self.committedEntryLimit = entryLimit / 2
        self.committedCostLimit = costLimit / 2
        self.images = ChatLoomBubbleImages(limit: options.imageLimit)
    }

    public func rowData(key: Int, revision: Int) -> Value {
        let value = presentation(key: key, revision: revision)
        if revision != 0 { return value }
        guard case let .record(fields) = value, fields["kind"] == .string("unsupported") else { return .null }
        return value
    }

    private var rejection = ""

    public func presentation(key: Int, revision: Int) -> Value {
        let request = Presentation(key: key, revision: revision)
        if let verification, verification.0 == request { return verification.1 }
        if let lease = current[key].flatMap({ leases[$0] }), lease.presentation == request {
            return lease.decision.value
        }
        return replacing[request]?.decision.value ?? .null
    }

    public func accepts(_ bubble: ChatLoomTextBubble) -> Bool {
        families.isSuperset(of: bubble.families) && (!bubble.families.contains(.reactions) || rowItem != nil)
    }

    private func admits(_ used: ChatLoomBubbleFamilies, key: Int) -> Bool {
        (families.isSuperset(of: used) || ChatDrawnRowsHooks.shared.isCompactMessageRow(rowItem?(key))) && (!used.contains(.reactions) || rowItem != nil)
    }

    public func link(_ target: String) -> ChatLoomTextBubble.Link? {
        for token in current.values {
            if let link = leases[token]?.decision.registration?.links[target] { return link }
        }
        return nil
    }

    public func regions(for key: Int) -> [(region: ChatLoomTextBubble.Region, frame: CGRect)] {
        registration(for: key)?.regions ?? []
    }

    public func region(at point: CGPoint, key: Int) -> ChatLoomTextBubble.Region? {
        regions(for: key).last(where: { $0.frame.contains(point) })?.region
    }

    public static let starsReactionSource = "chat-reaction-stars-effect"

    public static func hostsLayer(_ source: String) -> Bool {
        source == starsReactionSource || source.hasPrefix(ChatLoomDrawnInlineEmoji.reactionPrefix) || ChatLoomVisualStore.hostsLayer(source) || ChatLoomDrawnAudioLive.hostsLayer(source)
            || ChatLoomDrawnRich.hostsLayer(source) || ChatLoomDrawnSticker.hostsLayer(source) || ChatLoomDrawnCard.hostsLayer(source)
            || ChatLoomDrawnService.hostsTopicEmoji(source)
    }

    public func hostedLayer(source: String, size: CGSize) -> LoomHostedLayer? {
        if source == Self.starsReactionSource { return ChatDrawnRowsHooks.shared.makeStarsReactionLayer() }
        if source.hasPrefix(ChatLoomDrawnInlineEmoji.reactionPrefix) {
            let id = String(source.dropFirst(ChatLoomDrawnInlineEmoji.reactionPrefix.count))
            return images.stickerLayer(id, size: size) ?? inlineEmoji.reactionLayer(source, size: size)
        }
        if let layer = visual.hostedLayer(source: source) { return layer }
        if let layer = ChatLoomDrawnAudioLive.live(for: self)?.hostedLayer(source: source, size: size) { return layer }
        if let layer = ChatLoomDrawnSticker.hostedLayer(owner: self, source: source) { return layer }
        if let layer = ChatLoomDrawnCard.hostedLayer(owner: self, source: source) { return layer }
        if ChatLoomDrawnService.hostsTopicEmoji(source) { return ChatLoomDrawnService.hostedTopicEmoji(owner: self, source: source, size: size) }
        return ChatLoomDrawnRich.hostedLayer(owner: self, source: source)
    }

    public func pointerMoved() {
        visual.pointerMoved()
        ChatLoomRoundVideoLayer.pointerMoved()
        ChatLoomDrawnWebpageLiveLayer.pointerMoved()
    }

    private final class HostedLayersBase {
        let filter: LoomHostedLayerFilter?
        let layers: LoomHostedLayerFactory?

        init(filter: LoomHostedLayerFilter?, layers: LoomHostedLayerFactory?) {
            self.filter = filter
            self.layers = layers
        }
    }

    private static var hostedLayersBaseKey = 0

    public func installHostedLayers(on view: LoomView) {
        let base: HostedLayersBase
        if let existing = objc_getAssociatedObject(view, &Self.hostedLayersBaseKey) as? HostedLayersBase {
            base = existing
        } else {
            base = HostedLayersBase(filter: view.hostedLayerFilter, layers: view.hostedLayers)
            objc_setAssociatedObject(view, &Self.hostedLayersBaseKey, base, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        let previousFilter = base.filter
        let previousLayers = base.layers
        view.hostedLayerFilter = { element in
            if Self.hostsLayer(element.style.image) { return true }
            guard previousLayers != nil else { return false }
            return previousFilter?(element) ?? true
        }
        view.hostedLayers = { [weak self] element in
            if Self.hostsLayer(element.style.image) { return self?.hostedLayer(source: element.style.image, size: element.frame.size) }
            return previousLayers?(element)
        }
        view.pacesHostedStartsWhileScrolling = true
    }

    public func mediaControl(source: String, size: NSSize) -> LoomNativeControl? {
        if let control = ChatDrawnRowsHooks.shared.makeWidgetControl(self, source, size) { return control }
        if let control = ChatLoomDrawnRowChrome.control(source: source, owner: self, size: size) { return control }
        if let control = ChatDrawnRowsHooks.shared.serviceMediaControl(self, source, size) { return control }
        if let control = ChatLoomDrawnAudioLive.live(for: self)?.control(source: source, size: size) { return control }
        if let control = ChatLoomDrawnRich.mediaControl(owner: self, source: source, size: size) { return control }
        if let control = ChatLoomDrawnCard.mediaControl(owner: self, source: source, size: size) { return control }
        return nil
    }

    public func setVerification(key: Int, revision: Int, value: Value?) {
        verification = value.map { (Presentation(key: key, revision: revision), $0) }
    }

    public func token(for key: Int) -> ObjectIdentifier? {
        current[key]
    }

    public func registration(for key: Int) -> ChatLoomTextBubble.Registered? {
        current[key].flatMap { leases[$0]?.decision.registration }
    }

    public func begin(_ lifetime: AnyObject, key: Int, revision: Int, palette: Int, candidate: @autoclosure () -> Candidate) {
        let token = ObjectIdentifier(lifetime)
        guard leases[token] == nil else { return }
        if measures { starts[key, default: 0] += 1 }
        if let previous = current[key].flatMap({ leases[$0] }) {
            uncommit(previous)
        }
        let presentation = Presentation(key: key, revision: revision)
        install(lease(presentation, candidate(), palette: palette), token: token)
    }

    public func stage(_ revisions: [(key: Int, revision: Int?)], palette: Int, candidate: (Int) -> Candidate) {
        precondition(replacing.isEmpty)
        guard !revisions.isEmpty else { return }
        var changed: [(ObjectIdentifier, Presentation)] = []
        for (key, revision) in revisions {
            guard let token = current.removeValue(forKey: key), let previous = leases[token] else { continue }
            uncommit(previous)
            if let revision {
                replacing[previous.presentation] = previous
                changed.append((token, Presentation(key: key, revision: revision)))
            }
        }
        for (token, presentation) in changed {
            if measures { stagedAttempts += 1 }
            let key = presentation.key
            let previous = leases[token]?.decision.registration?.value
            install(lease(presentation, candidate(key), palette: palette, previous: previous), token: token)
        }
    }

    public func finishPublication(previousCount: Int, previousCost: Int) {
        for lease in replacing.values {
            if let registration = lease.decision.registration { release(registration) }
            images.release(lease.images)
        }
        replacing.removeAll(keepingCapacity: true)
        if registry.count < previousCount || registry.cost < previousCost { didFreeCapacity() }
    }

    public func end(_ lifetime: AnyObject) {
        let token = ObjectIdentifier(lifetime)
        guard let lease = leases.removeValue(forKey: token) else { return }
        let key = lease.presentation.key
        if current[key] == token {
            current[key] = nil
            uncommit(lease)
        }
        if let row = lease.decision.registration {
            release(row)
            didFreeCapacity()
        }
        images.release(lease.images)
    }

    private func lease(_ presentation: Presentation, _ candidate: Candidate, palette: Int, previous: Value? = nil) -> Lease {
        images.beginScope()
        var decision = prepare(candidate, for: presentation, palette: palette, previous: previous)
        if case var .drawn(row) = decision, let reply = (rowItem?(presentation.key) as? ChatHistoryMessageRow)?.compactReply,
           ChatLoomTextBubble.valid(reply.frame), case var .record(value) = row.value {
            if let replyPresentation = ChatLoomDrawnReply.admit(reply, prefix: "\(scope)/\(presentation.key).\(nextRegistration).reply.",
                                                               palette: palette, registry: registry, images: images,
                                                               remainingEntries: committedEntryLimit - committedEntries - row.registrations.count,
                                                               remainingCost: committedCostLimit - committedCost - row.cost) {
                value["reply"] = replyPresentation.value
                row.value = .record(value)
                row.registrations.append(contentsOf: replyPresentation.registrations)
                row.cost += replyPresentation.cost
                decision = .drawn(row)
            } else {
                release(row)
                decision = .capacityRejected
            }
        }
        if case var .drawn(row) = decision, row.families.contains(.reactions),
           let frame = row.regions.first(where: { $0.region == .reactions })?.frame,
           let reactions = ChatDrawnRowsHooks.shared.reactionsPresentation(rowItem?(presentation.key), frame, images),
           case var .record(value) = row.value {
            value["reactions"] = reactions
            row.value = .record(value)
            decision = .drawn(row)
        }
        let names = images.endScope()
        #if DEBUG
        if ChatHistoryTrace.enabled {
            let outcome: String
            switch decision {
            case .drawn: outcome = "drawn"
            case .hosted: outcome = "hosted"
            case .staleWidth: outcome = "staleWidth"
            case .capacityRejected: outcome = "capacity"
            }
            ChatHistoryTrace.log("drawn.lease key=\(presentation.key) rev=\(presentation.revision) decision=\(outcome)\(rejection.isEmpty ? "" : " reason=" + rejection)")
        }
        #endif
        guard decision.registration != nil else {
            images.release(names)
            return Lease(presentation: presentation, decision: decision)
        }
        return Lease(presentation: presentation, decision: decision, images: names)
    }

    private func install(_ lease: Lease, token: ObjectIdentifier) {
        let key = lease.presentation.key
        current[key] = token
        leases[token] = lease
        switch lease.decision {
        case let .drawn(row):
            committedEntries += row.registrations.count
            committedCost += row.cost
        case .staleWidth:
            stale.insert(key)
        case .capacityRejected:
            rejected.insert(key)
        case .hosted:
            break
        }
    }

    private func uncommit(_ lease: Lease) {
        let key = lease.presentation.key
        stale.remove(key)
        rejected.remove(key)
        if let row = lease.decision.registration {
            committedEntries -= row.registrations.count
            committedCost -= row.cost
        }
    }

    private func prepare(_ candidate: Candidate, for presentation: Presentation, palette: Int, previous: Value?) -> Decision {
        rejection = ""
        let key = presentation.key
        if measures { attempts[key, default: 0] += 1 }
        var remainingEntries: Int { committedEntryLimit - committedEntries }
        var remainingCost: Int { committedCostLimit - committedCost }

        func nextPrefix() -> String {
            nextRegistration += 1
            return "\(scope)/\(key).\(nextRegistration)"
        }

        func prefixForFamily(_ families: ChatLoomBubbleFamilies) -> String? {
            guard admits(families, key: key) else {
                if measures { familyRejects += 1 }
                rejection = "family"
                return nil
            }
            return nextPrefix()
        }

        switch candidate {
        case .hosted:
            rejection = "candidate"
            return .hosted
        case .staleWidth:
            return .staleWidth
        case let .unsupportedWarning(artwork):
            return artwork.drawnAdmit(images: images).map { .drawn($0) } ?? .hosted
        case let .service(row):
            guard acceptsService(row) else { return .hosted }
            return decision(for: row.admit(key: key, prefix: nextPrefix(), palette: palette, owner: self,
                                           remainingEntries: remainingEntries, remainingCost: remainingCost))
        case let .card(row):
            guard acceptsCard(row) else { return .hosted }
            return decision(for: row.admit(key: key, prefix: nextPrefix(), palette: palette, owner: self,
                                           remainingEntries: remainingEntries, remainingCost: remainingCost))
        case let .audio(audio):
            guard let prefix = prefixForFamily(audio.families) else { return .hosted }
            let admission = audio.admit(key: key, prefix: prefix, palette: palette, registry: registry, images: images,
                                              shape: shape, remainingEntries: remainingEntries, remainingCost: remainingCost)
            return decision(for: admission, diagnostics: .text)
        case let .bubble(bubble):
            guard let prefix = prefixForFamily(bubble.families) else { return .hosted }
            let admission = bubble.admit(key: key, prefix: prefix, palette: palette, registry: registry,
                                              images: images, shape: shape, remainingEntries: remainingEntries,
                                              remainingCost: remainingCost, previous: previous,
                                              observeAdmission: measures ? recordPhysicalPeak : nil)
            return decision(for: admission, diagnostics: .all)
        case let .visual(bubble):
            guard let prefix = prefixForFamily(bubble.families) else { return .hosted }
            let admission = bubble.admit(key: key, prefix: prefix, palette: palette, registry: registry,
                                              images: images, shape: shape, store: visual, remainingEntries: remainingEntries,
                                              remainingCost: remainingCost, observeAdmission: measures ? recordPhysicalPeak : nil)
            return decision(for: admission, diagnostics: .all)
        case let .sticker(sticker):
            guard let prefix = prefixForFamily(sticker.families) else { return .hosted }
            let admission = sticker.admit(key: key, prefix: prefix, palette: palette, registry: registry, images: images,
                                              remainingEntries: remainingEntries, remainingCost: remainingCost,
                                               observeAdmission: measures ? recordPhysicalPeak : nil, staticItem: rowItem?(key) as? any ChatDrawnStaticStickerRow)
            return decision(for: admission, diagnostics: .all)
        }
    }

    private enum AdmissionDiagnostics {
        case none
        case text
        case all
    }

    private func decision(for admission: ChatLoomTextBubble.Admission, diagnostics: AdmissionDiagnostics = .none) -> Decision {
        switch admission {
        case let .registered(row):
            if diagnostics != .none, measures { admissions += 1 }
            return .drawn(row)
        case .textRejected:
            if diagnostics != .none {
                if measures { textRejects += 1 }
                rejection = "text"
            }
            return .capacityRejected
        case .unsupported where diagnostics != .none:
            if measures { unsupportedRejects += 1 }
            rejection = "unsupported"
        case .generationRejected where diagnostics == .all:
            if measures { generationRejects += 1 }
            rejection = "generation"
        case .imagesRejected where diagnostics == .all:
            if measures { imageRejects += 1 }
            rejection = "images"
        default:
            break
        }
        return .hosted
    }

    private func release(_ row: ChatLoomTextBubble.Registered) {
        for part in row.registrations { registry.unregister(part.id) }
        if measures { retiredIDs += row.registrations.count }
    }

    private func didFreeCapacity() {
        guard !rejected.isEmpty else { return }
        availability += 1
        capacityAvailable?()
    }

    private func recordPhysicalPeak(_ cost: Int) {
        peakCount = max(peakCount, registry.count)
        peakCost = max(peakCost, cost)
    }
}
