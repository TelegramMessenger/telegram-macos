import Cocoa
import ChatHistoryModel
import ColorPalette
import CoreText
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaUtils
import TelegramMediaResources
import TelegramTheme
import HostedRows
import TGUIKit

enum ChatLoomBubbleShape: String {
    case masked
    case direct
}

struct ChatLoomAdmittedTexts {
    enum Failure: Error, Equatable {
        case textRejected
        case generationRejected

        var admission: ChatLoomTextBubble.Admission {
            switch self {
            case .textRejected: return .textRejected
            case .generationRejected: return .generationRejected
            }
        }
    }

    let batch: [(id: String, layout: LoomHostTextLayout)]
    let generations: [UInt64]
    let cost: Int

    var registrations: [ChatLoomTextBubble.Registration] {
        registrations(appending: [])
    }

    func registrations(appending extra: [ChatLoomTextBubble.Registration]) -> [ChatLoomTextBubble.Registration] {
        var result: [ChatLoomTextBubble.Registration] = []
        result.reserveCapacity(batch.count + extra.count)
        for index in batch.indices {
            result.append(ChatLoomTextBubble.Registration(id: batch[index].id, gen: generations[index]))
        }
        result.append(contentsOf: extra)
        return result
    }

    func makeSpans() -> [Value]? {
        var result: [Value] = []
        result.reserveCapacity(batch.count)
        for index in batch.indices {
            guard let generation = Int(exactly: generations[index]) else { return nil }
            let part = batch[index]
            result.append(LoomHostText.spans(id: part.id, generation: generation, text: part.layout.string as String))
        }
        return result
    }

    func unregister(from registry: LoomHostText) {
        for part in batch {
            registry.unregister(part.id)
        }
    }

    static func admit(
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
        return .success(ChatLoomAdmittedTexts(batch: batch, generations: generations, cost: cost))
    }
}

struct ChatLoomImageResource {
    let signal: Signal<ImageDataTransformation, NoError>
    let arguments: TransformImageArguments
    let cached: Signal<TransformImageResult?, NoError>
    let cache: (TransformImageResult) -> Void
    let fetch: (() -> Disposable)?

    init(signal: Signal<ImageDataTransformation, NoError>, arguments: TransformImageArguments, cached: Signal<TransformImageResult?, NoError>, cache: @escaping (TransformImageResult) -> Void, fetch: (() -> Disposable)?) {
        self.signal = signal
        self.arguments = arguments
        self.cached = cached
        self.cache = cache
        self.fetch = fetch
    }
}

final class ChatLoomBubbleImages {
    private final class Entry {
        var image: CGImage?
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
    private(set) var referenced = 0
    private(set) var evictions = 0
    let chrome = ChatLoomDrawnChromeAvatars()
    private var shownChecks: [Int: (state: Bool, read: Bool)] = [:]

    func checksAppearing(key: Int, state: Bool, read: Bool) -> (state: Bool, read: Bool) {
        let previous = shownChecks[key]
        shownChecks[key] = (state, read)
        guard let previous else { return (false, false) }
        return (state && !previous.state, read && !previous.read)
    }

    init(limit: Int = 256, idleLimit: Int? = nil, idleByteLimit: Int = 32 << 20) {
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

    func admit(_ batch: [CGImage]) -> [String]? {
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

    func sticker(_ file: TelegramMediaFile, account: Account, size: CGSize, message: Message? = nil, fallback: String = "") -> String? {
        let scale = System.backingScale
        let messageKey = message.map { ".\($0.id.peerId.toInt64()).\($0.id.namespace).\($0.id.id)" } ?? ""
        let name = "\(prefix)sticker.\(file.fileId.id).\(file.resource.id.stringRepresentation)\(messageKey).\(size.width).\(size.height).\(scale)"
        if let index = entries.index(forKey: name) {
            let stored = entries.keys[index]
            retain(stored)
            return stored
        }
        let bundle = file.resource as? LocalBundleResource
        let bundled: CGImage?
        if file.mimeType == "bundle/jpeg", let bundle, let icon = NSImage(named: bundle.name), icon.size.width > 0, icon.size.height > 0 {
            let image = icon.precomposed(bundle.color, scale: scale)
            let fitted = bundle.resize ? icon.size.aspectFitted(size) : icon.size
            let frame = CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height)
            bundled = generateImage(size, contextGenerator: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.draw(image, in: frame)
            }, scale: scale)
        } else {
            bundled = nil
        }
        let placeholder = bundled ?? Self.stickerPlaceholder(fallback, size: size, scale: scale)
        let cached = placeholder.map { TransformImageResult($0, bundled != nil) }
        let source: LoomMessageImages.Source
        if let message {
            source = LoomMessageImages.staticSticker(postbox: account.postbox, reference: .message(message: MessageReference(message), media: file), scale: scale)
        } else {
            source = LoomMessageImages.emoji(postbox: account.postbox, file: file, scale: scale)
        }
        let dimensions = source.dimensions.width > 0 && source.dimensions.height > 0 ? source.dimensions : size
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: dimensions.aspectFitted(size),
                                                boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale)
        let resource = ChatLoomImageResource(signal: source.signal, arguments: arguments, cached: .single(cached), cache: { _ in }, fetch: nil)
        return request(name: name, resource: resource) ? name : nil
    }

    private static func stickerPlaceholder(_ text: String, size: CGSize, scale: CGFloat) -> CGImage? {
        guard !text.isEmpty else { return nil }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: max(1, min(size.width, size.height) - 1))
        ]))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        return generateImage(size, contextGenerator: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: (size.width - width) / 2, y: (size.height - ascent - descent) / 2 + descent)
            CTLineDraw(line, context)
        }, scale: scale)
    }

    @discardableResult
    func request(name: String, resource: ChatLoomImageResource) -> Bool {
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

    func release(_ name: String) {
        if releaseReference(name) { trimIdle() }
    }

    private func releaseReference(_ name: String) -> Bool {
        guard let entry = entries[name], entry.refs > 0 else { return false }
        entry.refs -= 1
        guard entry.refs == 0 else { return false }
        referenced -= 1
        tick += 1
        entry.lastUse = tick
        entry.stop()
        return true
    }

    func release(_ batch: [String]) {
        var released = false
        for name in batch where releaseReference(name) { released = true }
        if released { trimIdle() }
    }

    func beginScope() {
        scopes.append([])
    }

    func endScope() -> [String] {
        scopes.popLast() ?? []
    }

    func image(_ name: String) -> CGImage? {
        entries[name]?.image ?? ChatLoomDrawnServiceImages.image(name)
    }

    func isReferenced(_ name: String) -> Bool {
        (entries[name]?.refs ?? 0) > 0
    }

    var count: Int { entries.count }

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

    static func render(_ data: ImageDataTransformation, arguments: TransformImageArguments) -> Signal<TransformImageResult?, NoError> {
        Signal { subscriber in
            let cancelled = Atomic(value: false)
            let draw = {
                LoomImagePipeline.background {
                    guard !cancelled.with({ $0 }) else { return }
                    let context = data.execute(arguments, data.data)
                    context?.isContent = true
                    subscriber.putNext(context.map { TransformImageResult($0.generateDisplayImage(), $0.isHighQuality) })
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

enum ChatLoomOutgoingFill {
    case stretch
    case viewport(String)
    case flat(CGImage)

    static func resolve(outgoing: Bool, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> Self? {
        guard outgoing, presentation.colors.bubbleBackground_outgoing.count > 1 else { return .stretch }
        let gradient = interaction.getGradientOffsetRect()
        if gradient.size == .zero {
            return flatImage(presentation.colors.blendedOutgoingColors).map { .flat($0) }
        }
        guard gradient.width.isFinite, gradient.height.isFinite, gradient.width > 0, gradient.height > 0 else { return nil }
        return .viewport(ChatLoomTextBubble.viewportFill(width: gradient.width, height: gradient.height))
    }

    var mode: String {
        if case let .viewport(mode) = self { return mode }
        return ChatLoomTextBubble.stretchFill
    }

    var isGradient: Bool {
        if case .viewport = self { return true }
        return false
    }

    func apply(_ backdrop: ChatLoomBubbleBackdrop) -> ChatLoomBubbleBackdrop {
        guard case let .flat(image) = self else { return backdrop }
        var result = backdrop
        result.fill = image
        return result
    }

    func apply(_ backdrop: ChatLoomBubbleBackdrop?) -> ChatLoomBubbleBackdrop? {
        backdrop.map { apply($0) }
    }

    private static var flatImages: [String: CGImage] = [:]

    private static func flatImage(_ color: NSColor) -> CGImage? {
        let key = (color.usingColorSpace(.sRGB)?.cgColor.components ?? []).map { String(format: "%.4f", $0) }.joined(separator: ",")
        if let image = flatImages[key] { return image }
        let image = generateImage(NSMakeSize(1, 1), contextGenerator: { size, ctx in
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
        }, scale: 1)
        if let image { flatImages[key] = image }
        return image
    }
}

struct ChatLoomBubbleBackdrop {
    let frame: CGRect
    var fill: CGImage
    let mask: CGImage
    let slice: String
    let assetScale: CGFloat
    var maskName: String? = nil

    static func make(mask: CGImage, insets: NSEdgeInsets, frame: CGRect, incoming: Bool, presentation: TelegramPresentationTheme) -> Self? {
        let assetScale = CGFloat(mask.width) / (insets.left + insets.right + 1)
        guard assetScale.isFinite, assetScale > 0,
              CGFloat(mask.height) == (insets.top + insets.bottom + 1) * assetScale,
              assetScale == presentation.scaleFactor else { return nil }
        guard frame.minX.isFinite, frame.minY.isFinite, frame.maxX.isFinite, frame.maxY.isFinite,
              frame.width > 0, frame.height > 0 else { return nil }
        let fill = incoming ? presentation.icons.chatGradientBubble_incoming : presentation.icons.chatGradientBubble_outgoing
        return Self(frame: frame, fill: fill, mask: mask, slice: "slice \(insets.top) \(insets.left) \(insets.bottom) \(insets.right)", assetScale: assetScale)
    }

    private static let hostedShape = LoomShape.of(sorted: ["assetScale", "base", "fill", "h", "hosted", "mask", "r", "slice", "w", "x", "y"])

    func hostedValue(revision: Int, baseColor: NSColor, images: ChatLoomBubbleImages) -> Value? {
        guard let names = images.admit([fill, mask]) else { return nil }
        let color = ChatInputAccessoryLoomContent.color(baseColor)
        return .record(LoomRecord(shape: Self.hostedShape, values: [
            ChatLoomDrawnRecord.number(assetScale), .string(color), .string(names[0]), ChatLoomDrawnRecord.number(frame.height),
            .bool(true), .string(names[1]), .int(revision), .string(slice), ChatLoomDrawnRecord.number(frame.width),
            ChatLoomDrawnRecord.number(frame.minX), ChatLoomDrawnRecord.number(frame.minY)
        ]))
    }
}

final class ChatLoomHostedBackdrop {
    let item: ObjectIdentifier
    let revision: Int
    let width: CGFloat
    let frame: CGRect
    let value: Value
    private weak var nativeBackdrop: ChatMessageBubbleBackdrop?

    init?(identity: ObjectIdentifier, baseColor base: NSColor, revision: Int, width: CGFloat, backdrop: ChatLoomBubbleBackdrop, images: ChatLoomBubbleImages) {
        guard let value = backdrop.hostedValue(revision: revision, baseColor: base, images: images) else { return nil }
        self.item = identity
        self.revision = revision
        self.width = width
        self.frame = backdrop.frame
        self.value = value
    }

    func mount(in view: ChatMessageBubbleBackdrop, paint: CALayer, gradient: CALayer, fill: CALayer) {
        if let nativeBackdrop, nativeBackdrop !== view { retire() }
        if view.mountLoomBackdrop(self, paint: paint, gradient: gradient, fill: fill) {
            nativeBackdrop = view
        }
    }

    func retire() {
        nativeBackdrop?.unmountLoomBackdrop(owner: self)
        nativeBackdrop = nil
    }
}


public struct ChatLoomBubbleFamilies: OptionSet, Hashable {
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

    static let names: [(String, ChatLoomBubbleFamilies)] = [
        ("gradient", .gradient), ("links", .links), ("entities", .entities), ("groups", .groups),
        ("headers", .headers), ("reactions", .reactions), ("status", .status), ("richtext", .richText), ("service", .service), ("visual", .visual),
        ("files", .files), ("music", .music), ("voice", .voice), ("round", .roundVideo),
        ("stickers", .stickers), ("dice", .dice), ("bigEmoji", .bigEmoji),
        ("serviceCards", .serviceCards), ("callRows", .callRows), ("activityRows", .activityRows), ("emptyPeer", .emptyPeer), ("all", .all)
    ] + chromeNames + richNames

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public init(list: String) {
        var value: ChatLoomBubbleFamilies = []
        for token in list.split(separator: ",") {
            let name = token.trimmingCharacters(in: .whitespaces)
            if let match = Self.names.first(where: { $0.0 == name }) { value.formUnion(match.1) }
        }
        self = value
    }

    public var list: String {
        Self.names.filter { $0.1 != .all && contains($0.1) }.map(\.0).joined(separator: ",")
    }

    static let configured: ChatLoomBubbleFamilies = ProcessInfo.processInfo.environment["TG_LOOM_CHAT_BUBBLE_FAMILIES"]
        .map(ChatLoomBubbleFamilies.init(list:)) ?? .all
}

enum ChatLoomReplyBar {
    private struct Key: Hashable {
        let colors: [UInt32]
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
    }

    private static var cache: [Key: CGImage] = [:]
    private static let cacheLock = NSLock()
    static let cacheLimit = 64

    static func image(colors: PeerNameColors.Colors, size: CGSize, scale: CGFloat) -> CGImage? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, size.height <= 4096,
              scale.isFinite, scale > 0 else { return nil }
        let key = Key(colors: [colors.main, colors.secondary, colors.tertiary].map { $0?.argb ?? 0 }, width: size.width, height: size.height, scale: scale)
        cacheLock.lock()
        let cached = cache[key]
        cacheLock.unlock()
        if let cached { return cached }
        let image = generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(colors.main.cgColor)
            drawBlockQuoteLine(ctx: ctx, blockFrame: CGRect(x: 0, y: 0, width: 3, height: size.height), radius: 3, lineWidth: 3,
                               tintColor: colors.main, secondaryTintColor: colors.secondary, tertiaryTintColor: colors.tertiary)
        }, scale: scale)
        guard let image else { return nil }
        cacheLock.lock()
        if cache.count >= cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[key] = image
        cacheLock.unlock()
        return image
    }
}

struct ChatLoomTextBubble {
    struct Text {
        let layout: ChatDrawnSelectableText
        let drawingSize: CGSize
        let origin: CGPoint
        var fold: ChatLoomDrawnTextFold?
        var smooth = false

        init(_ layout: ChatDrawnSelectableText, drawingSize: CGSize, origin: CGPoint, fold: ChatLoomDrawnTextFold? = nil, smooth: Bool = false) {
            self.layout = layout
            self.drawingSize = drawingSize
            self.origin = origin
            self.fold = fold
            self.smooth = smooth
        }

        var legacy: TextViewLayout? { layout as? TextViewLayout }
        var hosted: ChatHostSelectableText? { layout as? ChatHostSelectableText }

        private static let smoothFlags = Value.record(LoomRecord(["sm": .bool(true)]))

        var flags: Value {
            if let record = fold?.record, record != .null { return record }
            return smooth ? Self.smoothFlags : .null
        }
    }

    struct Check: Equatable {
        let image: CGImage
        let frame: CGRect

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.image === rhs.image && lhs.frame == rhs.frame
        }
    }

    struct Box: Equatable {
        let frame: CGRect
        let color: NSColor
        let radius: CGFloat
        let bar: Check?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.frame == rhs.frame && lhs.color.isEqual(rhs.color) && lhs.radius == rhs.radius && lhs.bar == rhs.bar
        }
    }

    struct Part {
        let suffix: String
        let text: Text
        var morph = false
        var updatesImmediately = false
    }

    enum Region: String {
        case senderName
        case adminBadge
        case forwardName
        case reply
        case replyInfo
        case reactions
        case spoiler
        case quoteExpand
        case codeCopy
        case avatar, inlineAvatar, forwardPhoto, status, verification, effect, sending, failed, psa, share, comments, commentsOverlay, via, boost, guestBadge, topic, factCheck, sideAction
        case media
        case caption
    }

    struct Extras {
        var parts: [Part] = []
        var marks: [Check] = []
        var boxes: [Box] = []
        var reactions: CGRect?
        var regions: [(region: Region, frame: CGRect)] = []
        var textRuns: [ChatLoomDrawnTextRun] = []
        var texts: [ChatLoomDrawnText] = []
        var rich: [ChatLoomDrawnElement] = []
        var anchors: [(id: String, frame: CGRect)] = []
        var media: [(source: String, frame: CGRect)] = []
        var shimmer: Check?
        var typingDots: Value?
    }

    struct Link {
        let value: Any
        let range: NSRange
        let layout: ChatDrawnSelectableText
    }

    let backdrop: ChatLoomBubbleBackdrop
    var frame: CGRect { backdrop.frame }
    var fill: CGImage { backdrop.fill }
    var mask: CGImage { backdrop.mask }
    var slice: String { backdrop.slice }
    var assetScale: CGFloat { backdrop.assetScale }
    let body: Text
    let time: Text?
    let edit: Text?
    let state: Check?
    let read: Check?
    var fillMode: String = ChatLoomTextBubble.stretchFill
    var extras = Extras()
    var families: ChatLoomBubbleFamilies = []
    var chrome: ChatLoomDrawnRowChrome?
    var isList = false
    var hidesBody = false

    static let stretchFill = "stretch"
    static let gradientOverhang: CGFloat = 30

    static func viewportFill(width: CGFloat, height: CGFloat) -> String {
        "viewport 0 \(Double(-gradientOverhang)) \(Double(width)) \(Double(height + gradientOverhang * 2))"
    }

    final class VerificationSnapshot: Equatable {
        private struct LineSnapshot: Equatable {
            let line: CTLine
            let frame: CGRect
            let penFlush: CGFloat

            init(_ source: TextViewLine) {
                line = source.line
                frame = source.frame
                penFlush = source.penFlush
            }

            static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.line === rhs.line && lhs.frame == rhs.frame && lhs.penFlush == rhs.penFlush
            }
        }

        private struct TextSnapshot: Equatable {
            let lines: [LineSnapshot]
            let layoutSize: CGSize
            let flush: CGFloat

            init(_ text: Text) {
                lines = text.legacy?.lines.map(LineSnapshot.init) ?? []
                layoutSize = text.layout.layoutSize
                flush = text.legacy?.penFlush ?? 0
            }
        }

        let bubble: ChatLoomTextBubble
        private let body: TextSnapshot
        private let time: TextSnapshot?
        private let edit: TextSnapshot?
        private let parts: [TextSnapshot]

        init(_ bubble: ChatLoomTextBubble) {
            self.bubble = bubble
            body = TextSnapshot(bubble.body)
            time = bubble.time.map(TextSnapshot.init)
            edit = bubble.edit.map(TextSnapshot.init)
            parts = bubble.extras.parts.map { TextSnapshot($0.text) }
        }

        static func == (lhs: VerificationSnapshot, rhs: VerificationSnapshot) -> Bool {
            func sameText(_ lhs: Text?, _ rhs: Text?) -> Bool {
                lhs?.layout === rhs?.layout && lhs?.drawingSize == rhs?.drawingSize && lhs?.origin == rhs?.origin
            }

            let a = lhs.bubble
            let b = rhs.bubble
            let sameParts = a.extras.parts.count == b.extras.parts.count
                && zip(a.extras.parts, b.extras.parts).allSatisfy { $0.suffix == $1.suffix && sameText($0.text, $1.text) }
            let sameMedia = a.extras.media.count == b.extras.media.count
                && zip(a.extras.media, b.extras.media).allSatisfy { $0.source == $1.source && $0.frame == $1.frame }
            return a.frame == b.frame && a.fill === b.fill && a.mask === b.mask && a.slice == b.slice && a.assetScale == b.assetScale
                && a.fillMode == b.fillMode && a.families == b.families
                && sameText(a.body, b.body) && sameText(a.time, b.time) && sameText(a.edit, b.edit) && sameParts
                && a.extras.marks == b.extras.marks && a.extras.boxes == b.extras.boxes && a.extras.reactions == b.extras.reactions
                && sameMedia
                && lhs.body == rhs.body && lhs.time == rhs.time && lhs.edit == rhs.edit && lhs.parts == rhs.parts
                && a.state == b.state && a.read == b.read
        }
    }

    private enum PlainAttributeKeys {
        static let font = NSAttributedString.Key.font.rawValue as NSString
        static let foregroundColor = NSAttributedString.Key.foregroundColor.rawValue as NSString
        static let paragraphStyle = NSAttributedString.Key.paragraphStyle.rawValue as NSString
    }

    enum AttributeKeys {
        static let base: Set<String> = [
            NSAttributedString.Key.font.rawValue, NSAttributedString.Key.foregroundColor.rawValue,
            NSAttributedString.Key.paragraphStyle.rawValue, TGUIKitAccessibility.spokenTextAttribute.rawValue
        ]
        static let links: Set<String> = [NSAttributedString.Key.link.rawValue]
        static let entities: Set<String> = [
            NSAttributedString.Key.strikethroughStyle.rawValue, NSAttributedString.Key.underlineStyle.rawValue,
            TextInputAttributes.bold.rawValue, TextInputAttributes.italic.rawValue, TextInputAttributes.monospace.rawValue,
            TextInputAttributes.strikethrough.rawValue, TextInputAttributes.underline.rawValue,
            TextInputAttributes.textMention.rawValue, TextInputAttributes.textUrl.rawValue,
            TextInputAttributes.formattedDate.rawValue
        ]

        static func present(_ string: NSAttributedString) -> Set<String> {
            var keys: Set<String> = []
            string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: .longestEffectiveRangeNotRequired) { attributes, _, _ in
                for key in attributes.keys { keys.insert(key.rawValue) }
            }
            return keys
        }

        static func vouched(_ families: ChatLoomBubbleFamilies) -> Set<String> {
            var keys: Set<String> = []
            if families.contains(.links) { keys.formUnion(links) }
            if families.contains(.entities) { keys.formUnion(entities) }
            if families.contains(.richText) { keys.formUnion(ChatLoomDrawnHostText.keys) }
            return keys
        }
    }

    private static func structurallyPlain(_ layout: TextViewLayout) -> Bool {
        !layout.hasBlock && layout.maskBlockImage.1 == nil && layout.blockQuotes.isEmpty
            && layout.embeddedItems.isEmpty && !layout.isBigEmoji
            && (layout.cutout == nil || (layout.cutout?.topLeft == nil && layout.cutout?.bottomRight == nil && !layout.lines.contains(where: { $0.penFlush == 1 })))
            && layout.maxGlyphDrawCount == nil
            && layout.additionalSelections.isEmpty && !layout.lines.isEmpty
    }

    static func plain(_ layout: TextViewLayout) -> Bool {
        guard structurallyPlain(layout) else { return false }
        let string = layout.attributedString as CFAttributedString
        let length = CFAttributedStringGetLength(string)
        let font = Unmanaged.passUnretained(PlainAttributeKeys.font).toOpaque()
        let foregroundColor = Unmanaged.passUnretained(PlainAttributeKeys.foregroundColor).toOpaque()
        let paragraphStyle = Unmanaged.passUnretained(PlainAttributeKeys.paragraphStyle).toOpaque()
        var index = 0
        while index < length {
            var range = CFRange()
            let attributes = CFAttributedStringGetAttributes(string, index, &range)!
            let count = CFDictionaryGetCount(attributes)
            if count > 0 {
                guard count <= 3 else { return false }
                let knownCount = (CFDictionaryContainsKey(attributes, font) ? 1 : 0)
                    + (CFDictionaryContainsKey(attributes, foregroundColor) ? 1 : 0)
                    + (CFDictionaryContainsKey(attributes, paragraphStyle) ? 1 : 0)
                guard count == knownCount else { return false }
            }
            index = range.location + range.length
        }
        return true
    }

    static func textFamilies(_ layout: TextViewLayout) -> ChatLoomBubbleFamilies? {
        guard ChatLoomDrawnHostText.admissible(layout) else { return nil }
        if plain(layout) { return [] }
        var used: ChatLoomBubbleFamilies = ChatLoomDrawnHostText.structural(layout) ? [.richText] : []
        let string = layout.attributedString
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            for key in attributes.keys {
                let name = key.rawValue
                if AttributeKeys.base.contains(name) { continue }
                if AttributeKeys.links.contains(name) {
                    used.insert(.links)
                } else if AttributeKeys.entities.contains(name) {
                    used.insert(.entities)
                } else if ChatLoomDrawnHostText.keys.contains(name) {
                    used.insert(.richText)
                }
            }
        }
        if !layout.linkStrokeFills.isEmpty { used.insert(.links) }
        if layout.lines.contains(where: { !$0.strikethroughFills.isEmpty || !$0.underlineFills.isEmpty }) { used.insert(.entities) }
        return used
    }

    static func links(_ layout: ChatDrawnSelectableText, prefix: String) -> (ranges: [(range: NSRange, target: String)], values: [String: Link]) {
        var ranges: [(range: NSRange, target: String)] = []
        var values: [String: Link] = [:]
        let string = layout.attributedString
        string.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
            guard let value, range.length > 0 else { return }
            let target = "\(prefix)#\(ranges.count)"
            ranges.append((range, target))
            values[target] = Link(value: value, range: range, layout: layout)
        }
        return (ranges, values)
    }

    static func hostLayout(_ layout: TextViewLayout, drawingSize: CGSize, paletteIdentity: Int,
                           families: ChatLoomBubbleFamilies = [], links: [(range: NSRange, target: String)] = [],
                           fold: ChatLoomDrawnTextFold? = nil) -> LoomHostTextLayout? {
        if families.intersection([.links, .entities, .richText]).isEmpty {
            guard plain(layout) || (textFamilies(layout).map { families.isSuperset(of: $0) } ?? false) else { return nil }
        } else {
            guard let used = textFamilies(layout), families.isSuperset(of: used) else { return nil }
        }
        guard valid(CGRect(origin: .zero, size: drawingSize)),
              valid(CGRect(origin: .zero, size: layout.layoutSize)),
              let lineHeight = layout.lines.first?.frame.height, lineHeight.isFinite, lineHeight > 0 else { return nil }
        let origins = ChatLoomDrawnHostText.origins(layout, drawingSize: drawingSize)
        guard origins.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        var fills: [(rect: CGRect, color: CGColor)] = []
        for (line, origin) in zip(layout.lines, origins) {
            for strike in line.strikethroughFills {
                fills.append((CGRect(x: origin.x + strike.frame.minX, y: line.frame.minY - strike.frame.height / 2,
                                     width: strike.frame.width, height: .borderSize), strike.color.cgColor))
            }
            for underline in line.underlineFills {
                fills.append((CGRect(x: origin.x + underline.frame.minX, y: line.frame.minY + 1,
                                     width: underline.frame.width, height: .borderSize), underline.color.cgColor))
            }
        }
        let rich = families.contains(.richText) ? ChatLoomDrawnHostText.extras(layout, fold: fold, drawingSize: drawingSize) : ChatLoomDrawnHostText.Extras()
        let backgroundFills = layout.linkStrokeFills.map { (rect: $0.frame, color: $0.color.cgColor) } + rich.backgroundFills
        return LoomHostTextLayout(lines: layout.lines.map(\.line), origins: origins, size: fold?.size ?? layout.layoutSize,
                                  lineHeight: lineHeight, string: layout.attributedString, paletteIdentity: paletteIdentity,
                                  supported: true, links: links, fills: fills, backgroundFills: backgroundFills,
                                  vouchedKeys: AttributeKeys.vouched(families).union(AttributeKeys.present(layout.attributedString)), spoilers: rich.spoilers, spoilerColor: rich.spoilerColor,
                                  emojis: rich.emojis, decoration: rich.decoration)
    }

    @inline(__always)
    static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    static func color(_ color: NSColor) -> String {
        color.loomHex(in: .sRGB, uppercase: false) ?? ChatInputAccessoryLoomContent.color(color)
    }

    static func make(_ row: HostedRowItem, width: CGFloat, textOffset: CGFloat) -> Self? {
        if ChatLoomDrawnRich.owns(row) { return nil }
        guard let item = row as? ChatHistoryMessageRow, let layout = item.textRowLayout(width: width, textOffset: textOffset) else { return nil }
        return make(layout)
    }

    private static var hiddenBody: Text {
        Text(ChatLoomDrawnRichTextReveal.blank() ?? TextViewLayout(NSAttributedString()), drawingSize: CGSize(width: 1, height: 1), origin: .zero)
    }

    static func make(_ layout: ChatHistoryTextRowLayout) -> Self {
        var extras = layout.extras
        extras.texts = drawnTexts(body: layout.body, time: layout.time, stamp: layout.stamp, parts: extras.parts, richTexts: extras.texts, chrome: layout.chrome)
        var bubble = Self(backdrop: layout.backdrop, body: layout.body ?? hiddenBody, time: layout.time, edit: layout.edit, state: layout.state, read: layout.read,
                          fillMode: layout.fillMode, extras: extras, families: layout.families, chrome: layout.chrome.isEmpty ? nil : layout.chrome, isList: layout.isList)
        bubble.hidesBody = layout.hidesBody || layout.body == nil
        return bubble
    }

    private static let shape = LoomShape.of(sorted: [
        "assetScale", "boxes", "chrome", "direct", "dx", "dy", "edit", "ex", "ey", "fill", "fm", "h", "list", "marks", "mask", "media", "parts",
        "read", "rh", "rw", "rx", "ry", "sh", "slice", "state", "sw", "sx", "sy", "text", "tf", "time", "tx", "ty", "w", "x", "y"
    ])
    private static let partShape = LoomShape.of(sorted: ["f", "s", "x", "y"])
    private static let morphFlagsShape = LoomShape.of(sorted: ["mf"])
    private static let shimmerShape = LoomShape.of(sorted: ["c", "h", "i", "n", "sh", "w", "x", "y"])

    struct Registration {
        let id: String
        let gen: UInt64

        func isValid(in registry: LoomHostText, palette: Int) -> Bool {
            guard let entry = registry.entry(id) else { return false }
            return entry.generation == gen && entry.layout.supported && entry.layout.paletteIdentity == palette
        }
    }

    struct Registered {
        let verificationSnapshot: VerificationSnapshot?
        var value: Value
        var registrations: [Registration]
        var cost: Int
        var links: [String: Link] = [:]
        var regions: [(region: Region, frame: CGRect)] = []
        var families: ChatLoomBubbleFamilies = []
        var textRuns: [ChatLoomDrawnTextRun] = []
        var texts: [ChatLoomDrawnText] = []
        var anchors: [(id: String, frame: CGRect)] = []

        func isValid(in registry: LoomHostText, palette: Int) -> Bool {
            registrations.allSatisfy { $0.isValid(in: registry, palette: palette) }
        }
    }

    enum Admission {
        case unsupported
        case textRejected
        case generationRejected
        case imagesRejected
        case registered(Registered)
    }

    fileprivate func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages, shape: ChatLoomBubbleShape,
                           remainingEntries: Int, remainingCost: Int, verificationSnapshot: VerificationSnapshot?,
                           observeAdmission: ((Int) -> Void)?) -> Admission {
        var parts = [("t", body)]
        if let time { parts.append(("d", time)) }
        let editIndex = parts.count
        if let edit { parts.append(("e", edit)) }
        let partStart = parts.count
        parts += extras.parts.map { ($0.suffix, $0.text) }
        let textUse = families.intersection([.links, .entities, .richText])
        var links: [String: Link] = [:]
        guard parts.count <= remainingEntries else { return .textRejected }
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        batch.reserveCapacity(parts.count)
        for (part, text) in parts {
            let id = "\(prefix).\(part)"
            if let legacy = text.legacy, let prebuilt = ChatLoomDrawnRichTextHost.prebuilt(legacy, id: id, palette: palette) {
                links.merge(prebuilt.links) { current, _ in current }
                batch.append((id, prebuilt.layout))
                continue
            }
            let table: (ranges: [(range: NSRange, target: String)], values: [String: Link])
            if textUse.contains(.links) {
                table = Self.links(text.layout, prefix: id)
            } else {
                table = ([], [:])
            }
            guard let layout = Self.hostLayout(text.layout, drawingSize: text.drawingSize, paletteIdentity: palette,
                                               families: textUse, links: table.ranges, fold: text.fold) else { return .unsupported }
            links.merge(table.values) { current, _ in current }
            batch.append((id, layout))
        }
        let admitted: ChatLoomAdmittedTexts
        switch ChatLoomAdmittedTexts.admit(batch, in: registry, remainingEntries: remainingEntries, remainingCost: remainingCost,
                                           observeAdmission: observeAdmission) {
        case let .success(result): admitted = result
        case let .failure(failure): return failure.admission
        }
        var committed = false
        defer {
            if !committed { admitted.unregister(from: registry) }
        }
        let cost = admitted.cost

        var pictures: [CGImage] = [fill, mask]
        let stateIndex = state.map { check -> Int in pictures.append(check.image); return pictures.count - 1 }
        let readIndex = read.map { check -> Int in pictures.append(check.image); return pictures.count - 1 }
        let markStart = pictures.count
        pictures += extras.marks.map(\.image)
        let barIndices = extras.boxes.map { box in box.bar.map { bar -> Int in pictures.append(bar.image); return pictures.count - 1 } }
        let richStart = pictures.count
        pictures += extras.rich.flatMap(\.images)
        guard let names = images.admit(pictures) else { return .imagesRejected }
        var chromeValue: Value = .null
        var chromeRegistrations: [Registration] = []
        var chromeCost = 0
        if let chrome {
            guard let admitted = chrome.admit(key: key, prefix: "\(prefix).c", palette: palette, registry: registry, images: images,
                                              remainingEntries: remainingEntries - batch.count, remainingCost: remainingCost - cost) else { return .unsupported }
            chromeValue = admitted.value
            chromeRegistrations = admitted.registrations
            chromeCost = admitted.cost
            links.merge(admitted.links) { current, _ in current }
        }

        guard let spans = admitted.makeSpans() else { return .generationRejected }
        let registrations = admitted.registrations(appending: chromeRegistrations)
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
        let markValues = extras.marks.enumerated().map { index, mark -> Value in
            ChatLoomDrawnRecord.mark(names[markStart + index], frame: mark.frame)
        }
        let boxValues = zip(extras.boxes, barIndices).map { box, barIndex -> Value in
            ChatLoomDrawnRecord.box(frame: box.frame, color: box.color, radius: box.radius,
                                    barName: barIndex.map { .string(names[$0]) } ?? .null, barFrame: box.bar?.frame ?? .zero)
        }
        let placedValues: [Value] = extras.media.map { placed in
            ChatLoomDrawnRecord.media(placed.source, frame: placed.frame)
        }
        var record = LoomRecord(shape: Self.shape, values: [
            ChatLoomDrawnRecord.number(assetScale), .list(boxValues), chromeValue, .bool(shape == .direct),
            ChatLoomDrawnRecord.number(time?.origin.x ?? 0), ChatLoomDrawnRecord.number(time?.origin.y ?? 0),
            edit == nil ? .null : spans[editIndex], ChatLoomDrawnRecord.number(edit?.origin.x ?? 0), ChatLoomDrawnRecord.number(edit?.origin.y ?? 0),
            .string(names[0]), .string(fillMode), ChatLoomDrawnRecord.number(frame.height), .bool(isList), .list(markValues),
            .string(backdrop.maskName ?? names[1]), .list(placedValues), .list(partValues),
            readIndex.map { .string(names[$0]) } ?? .null,
            ChatLoomDrawnRecord.number(readFrame.height), ChatLoomDrawnRecord.number(readFrame.width),
            ChatLoomDrawnRecord.number(readFrame.minX), ChatLoomDrawnRecord.number(readFrame.minY),
            ChatLoomDrawnRecord.number(stateFrame.height), .string(slice), stateIndex.map { .string(names[$0]) } ?? .null,
            ChatLoomDrawnRecord.number(stateFrame.width), ChatLoomDrawnRecord.number(stateFrame.minX), ChatLoomDrawnRecord.number(stateFrame.minY),
            spans[0], body.flags, time == nil ? .list([]) : spans[1], ChatLoomDrawnRecord.number(body.origin.x),
            ChatLoomDrawnRecord.number(body.origin.y), ChatLoomDrawnRecord.number(frame.width),
            ChatLoomDrawnRecord.number(frame.minX), ChatLoomDrawnRecord.number(frame.minY)
        ])
        let appearing = images.checksAppearing(key: key, state: stateIndex != nil, read: readIndex != nil)
        record["sg"] = .bool(appearing.state)
        record["rg"] = .bool(appearing.read)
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
        if let typingDots = extras.typingDots { record["typingDots"] = typingDots }
        if hidesBody { record["hb"] = .bool(true) }
        if !blockValues.isEmpty { record["blocks"] = .list(blockValues) }
        if extras.parts.contains(where: { $0.suffix.hasPrefix("~") }) { record["x5t"] = .list(extras.parts.indices.map { spans[partStart + $0] }) }
        let value = Value.record(record)
        committed = true
        return .registered(Registered(verificationSnapshot: verificationSnapshot, value: value, registrations: registrations, cost: cost + chromeCost,
                                      links: links, regions: extras.regions, families: families, textRuns: extras.textRuns, texts: extras.texts, anchors: extras.anchors))
    }
}

final class ChatLoomDrawnRows {
    static let candidateLimit = 512
    static let entryLimit = candidateLimit * 2 * 3
    static let costLimit = 8 * 1024 * 1024

    struct Options {
        var entryLimit = ChatLoomDrawnRows.entryLimit
        var costLimit = ChatLoomDrawnRows.costLimit
        var imageLimit = 256
        var measures = false
        var capturesVerificationGeometry = false
        var showsHostedBackdrops = false
        var families = ChatLoomBubbleFamilies.configured
    }

    enum Candidate {
        case hosted
        case staleWidth
        case bubble(ChatLoomTextBubble)
        case hostedBackdrop(ObjectIdentifier, NSColor, CGFloat, ChatLoomBubbleBackdrop)
        case service(ChatLoomDrawnService)
        case unsupportedWarning(ChatUnsupportedWarningLoomLibrary.Artwork)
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
        case hostedBackdrop(ChatLoomHostedBackdrop)

        var registration: ChatLoomTextBubble.Registered? {
            if case let .drawn(row) = self { return row }
            return nil
        }

        var backdrop: ChatLoomHostedBackdrop? {
            if case let .hostedBackdrop(backdrop) = self { return backdrop }
            return nil
        }

        var value: Value {
            registration?.value ?? backdrop?.value ?? .null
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

    let scope = "chathistory-\(UUID().uuidString)"
    let registry: LoomHostText
    let images: ChatLoomBubbleImages
    let inlineEmoji = ChatLoomDrawnInlineEmoji()
    let committedEntryLimit: Int
    let committedCostLimit: Int
    let textOffset: CGFloat
    let shape: ChatLoomBubbleShape
    let showsHostedBackdrops: Bool
    let families: ChatLoomBubbleFamilies
    var rowItem: ((Int) -> HostedRowItem?)?
    lazy var visual = ChatLoomVisualStore(owner: self)
    lazy var serviceState = ChatLoomDrawnServiceState()
    lazy var cardState = ChatLoomDrawnCardState()
    lazy var actionsState = ChatLoomDrawnRowActionsState()
    let stickerContents = NSMapTable<NSNumber, ChatMediaContentView>.strongToWeakObjects()
    private let measures: Bool
    private let capturesVerificationGeometry: Bool
    private var leases: [ObjectIdentifier: Lease] = [:]
    private var current: [Int: ObjectIdentifier] = [:]
    private var replacing: [Presentation: Lease] = [:]
    private var rejected: Set<Int> = []
    private var stale: Set<Int> = []
    private var committedEntries = 0
    private var committedCost = 0
    private var nextRegistration = 0
    private var verification: (Presentation, Value)?
    private(set) var availability = 0
    var capacityAvailable: (() -> Void)?
    private(set) var starts: [Int: Int] = [:]
    private(set) var attempts: [Int: Int] = [:]
    private(set) var stagedAttempts = 0
    private(set) var retiredIDs = 0
    private(set) var admissions = 0
    private(set) var peakCount = 0
    private(set) var peakCost = 0
    private(set) var textRejects = 0
    private(set) var generationRejects = 0
    private(set) var imageRejects = 0
    private(set) var familyRejects = 0
    private(set) var unsupportedRejects = 0
    private(set) var drawnFamilies: [Int: ChatLoomBubbleFamilies] = [:]
    #if DEBUG || LOOM_BENCH
    private(set) var compactHosted: [String: Int] = [:]
    #endif

    var realizedCount: Int { current.count }
    var realizedKeys: Set<Int> { Set(current.keys) }
    var realizedKeyView: Dictionary<Int, ObjectIdentifier>.Keys { current.keys }
    var staleKeys: Set<Int> { stale }
    var capacityRejectedKeys: Set<Int> { rejected }
    var registered: [Int: ChatLoomTextBubble.Registered] {
        current.compactMapValues { leases[$0]?.decision.registration }
    }

    var familyReport: String {
        var counts: [String: Int] = [:]
        for (_, row) in registered {
            for (name, family) in ChatLoomBubbleFamilies.names where family != .all && row.families.contains(family) {
                counts[name, default: 0] += 1
            }
        }
        return counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }.joined(separator: ",")
    }

    var report: String {
        "scope=\(scope) realized=\(realizedCount) starts=\(starts.values.reduce(0, +)) attempts=\(attempts.values.reduce(0, +)) stagedAttempts=\(stagedAttempts) admissions=\(admissions) retiredIDs=\(retiredIDs) registry=\(registry.count) cost=\(registry.cost) peakRegistry=\(peakCount) peakCost=\(peakCost) textRejects=\(textRejects) generationRejects=\(generationRejects) imageRejects=\(imageRejects) familyRejects=\(familyRejects) unsupportedRejects=\(unsupportedRejects) families=\(families.list) drawnFamilies=[\(familyReport)] imageSlots=\(images.count) committedEntryLimit=\(committedEntryLimit) committedCostLimit=\(committedCostLimit)"
    }

    init(textOffset: CGFloat, shape: ChatLoomBubbleShape = .masked, options: Options = .init()) {
        self.textOffset = textOffset
        self.shape = shape
        self.showsHostedBackdrops = options.showsHostedBackdrops
        self.families = options.families
        self.measures = options.measures
        self.capturesVerificationGeometry = options.capturesVerificationGeometry
        let entryLimit = max(0, min(options.entryLimit, Self.entryLimit))
        let costLimit = max(0, min(options.costLimit, Self.costLimit))
        self.registry = LoomHostText(limit: entryLimit, costLimit: costLimit, keepsTextForRegistration: true)
        self.committedEntryLimit = entryLimit / 2
        self.committedCostLimit = costLimit / 2
        self.images = ChatLoomBubbleImages(limit: options.imageLimit)
    }

    func libraries() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { [weak self] arguments in
            guard let self, Thread.isMainThread, arguments.count == 2,
                  case let .int(key) = arguments[0], case let .int(revision) = arguments[1] else { return .null }
            let value = self.presentation(key: key, revision: revision)
            if revision == 0 {
                guard case let .record(fields) = value, fields["kind"] == .string("unsupported") else { return .null }
            }
            return value
        }
        return libraries
    }

    private var rejection = ""

    func presentation(key: Int, revision: Int) -> Value {
        let request = Presentation(key: key, revision: revision)
        if let verification, verification.0 == request { return verification.1 }
        if let lease = current[key].flatMap({ leases[$0] }), lease.presentation == request {
            return lease.decision.value
        }
        return replacing[request]?.decision.value ?? .null
    }

    func hostedBackdrop(for key: Int) -> ChatLoomHostedBackdrop? {
        current[key].flatMap { leases[$0]?.decision.backdrop }
    }

    func accepts(_ bubble: ChatLoomTextBubble) -> Bool {
        families.isSuperset(of: bubble.families) && (!bubble.families.contains(.reactions) || rowItem != nil)
    }

    private func admits(_ used: ChatLoomBubbleFamilies, key: Int) -> Bool {
        (families.isSuperset(of: used) || ChatLoomHistoryList.isCompactMessageRow(rowItem?(key))) && (!used.contains(.reactions) || rowItem != nil)
    }

    func draws(_ item: HostedRowItem, width: CGFloat) -> Bool {
        return ChatLoomTextBubble.make(item, width: width, textOffset: textOffset).map(accepts) ?? false
    }

    func link(_ target: String) -> ChatLoomTextBubble.Link? {
        for token in current.values {
            if let link = leases[token]?.decision.registration?.links[target] { return link }
        }
        return nil
    }

    func regions(for key: Int) -> [(region: ChatLoomTextBubble.Region, frame: CGRect)] {
        registration(for: key)?.regions ?? []
    }

    func region(at point: CGPoint, key: Int) -> ChatLoomTextBubble.Region? {
        regions(for: key).last(where: { $0.frame.contains(point) })?.region
    }

    static func hostsLayer(_ source: String) -> Bool {
        source.hasPrefix(ChatLoomDrawnInlineEmoji.reactionPrefix) || ChatLoomVisualStore.hostsLayer(source) || ChatLoomDrawnAudioLive.hostsLayer(source) || ChatLoomDrawnRich.hostsLayer(source)
    }

    func hostedLayer(source: String, size: CGSize) -> LoomHostedLayer? {
        if source.hasPrefix(ChatLoomDrawnInlineEmoji.reactionPrefix) { return inlineEmoji.reactionLayer(source, size: size) }
        if let layer = visual.hostedLayer(source: source) { return layer }
        if let layer = ChatLoomDrawnAudioLive.live(for: self)?.hostedLayer(source: source, size: size) { return layer }
        return ChatLoomDrawnRich.hostedLayer(owner: self, source: source)
    }

    func playbackCensus(in view: NSView) -> (players: Int, playing: Int, playingOutside: Int, playingOffscreen: Int) {
        let visual = self.visual.playerLayers.map { ($0.isPlaying, $0.placement(in: view)) }
        let round = ChatLoomRoundVideoLayer.all.map { ($0.isPlaying, $0.placement(in: view)) }
        let webpage = ChatLoomDrawnWebpageLiveLayer.all.map { ($0.isPlaying, $0.placement(in: view)) }
        var players = 0
        var playing = 0
        var outside = 0
        var offscreen = 0
        for (isPlaying, placement) in visual + round + webpage {
            guard let placement else { continue }
            players += 1
            guard isPlaying else { continue }
            playing += 1
            let visible = placement.visible
            let margin = visible.insetBy(dx: -visible.width * 0.5, dy: -max(200, visible.height * 0.5))
            if !placement.rect.intersects(visible) { outside += 1 }
            if !placement.rect.intersects(margin) { offscreen += 1 }
        }
        return (players, playing, outside, offscreen)
    }

    func pointerMoved() {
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

    func installHostedLayers(on view: LoomView) {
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

    func mediaControl(source: String, size: NSSize) -> LoomNativeControl? {
        if source == ChatLoomDrawnStarsReactionEffect.source { return ChatLoomDrawnStarsReactionEffect() }
        if let control = ChatDrawnWidgetControl.make(owner: self, source: source, size: size) { return control }
        if let control = ChatLoomDrawnRowChrome.control(source: source, owner: self, size: size) { return control }
        if let control = ChatLoomDrawnService.mediaControl(owner: self, source: source, size: size) { return control }
        if let control = ChatLoomDrawnAudioLive.live(for: self)?.control(source: source, size: size) { return control }
        if let control = ChatLoomDrawnSticker.mediaControl(owner: self, source: source) { return control }
        if let control = ChatLoomDrawnRich.mediaControl(owner: self, source: source, size: size) { return control }
        if let control = ChatLoomDrawnCardMediaControl.make(owner: self, source: source, size: size) { return control }
        return nil
    }

    func setVerification(key: Int, revision: Int, value: Value?) {
        verification = value.map { (Presentation(key: key, revision: revision), $0) }
    }

    func token(for key: Int) -> ObjectIdentifier? {
        current[key]
    }

    func registration(for key: Int) -> ChatLoomTextBubble.Registered? {
        current[key].flatMap { leases[$0]?.decision.registration }
    }

    func begin(_ lifetime: AnyObject, key: Int, revision: Int, palette: Int, candidate: @autoclosure () -> Candidate) {
        let token = ObjectIdentifier(lifetime)
        guard leases[token] == nil else { return }
        if measures { starts[key, default: 0] += 1 }
        if let previous = current[key].flatMap({ leases[$0] }) {
            uncommit(previous)
        }
        let presentation = Presentation(key: key, revision: revision)
        install(lease(presentation, candidate(), palette: palette), token: token)
    }

    func stage(_ revisions: [(key: Int, revision: Int?)], palette: Int, candidate: (Int) -> Candidate) {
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
            install(lease(presentation, candidate(key), palette: palette), token: token)
        }
    }

    func finishPublication(previousCount: Int, previousCost: Int) {
        for lease in replacing.values {
            if let registration = lease.decision.registration { release(registration) }
            lease.decision.backdrop?.retire()
            images.release(lease.images)
        }
        replacing.removeAll(keepingCapacity: true)
        if registry.count < previousCount || registry.cost < previousCost { didFreeCapacity() }
    }

    func end(_ lifetime: AnyObject) {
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
        lease.decision.backdrop?.retire()
        images.release(lease.images)
    }

    private func lease(_ presentation: Presentation, _ candidate: Candidate, palette: Int) -> Lease {
        images.beginScope()
        var decision = prepare(candidate, for: presentation, palette: palette)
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
                row.regions.append((.reply, reply.frame))
                if let infoFrame = replyPresentation.infoFrame { row.regions.append((.replyInfo, infoFrame)) }
                decision = .drawn(row)
            } else {
                release(row)
                decision = .capacityRejected
            }
        }
        if case var .drawn(row) = decision, row.families.contains(.reactions),
           let frame = row.regions.first(where: { $0.region == .reactions })?.frame,
           let layout = ChatLoomDrawnReactions.layout(rowItem?(presentation.key)), case var .record(value) = row.value {
            value["reactions"] = ChatLoomDrawnReactions.presentation(layout, frame: frame, images: images)
            row.value = .record(value)
            decision = .drawn(row)
        }
        let names = images.endScope()
        #if DEBUG || LOOM_BENCH
        if ChatHistoryTrace.enabled {
            let outcome: String
            switch decision {
            case .drawn: outcome = "drawn"
            case .hosted: outcome = "hosted"
            case .staleWidth: outcome = "staleWidth"
            case .capacityRejected: outcome = "capacity"
            case .hostedBackdrop: outcome = "backdrop"
            }
            ChatHistoryTrace.log("drawn.lease key=\(presentation.key) rev=\(presentation.revision) decision=\(outcome)\(rejection.isEmpty ? "" : " reason=" + rejection)")
        }
        #endif
        guard decision.registration != nil || decision.backdrop != nil else {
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
            #if DEBUG || LOOM_BENCH
            noteCompactHosted(key, "stale")
            #endif
        case .capacityRejected:
            rejected.insert(key)
            #if DEBUG || LOOM_BENCH
            noteCompactHosted(key, "capacity")
            #endif
        case .hosted, .hostedBackdrop:
            #if DEBUG || LOOM_BENCH
            noteCompactHosted(key, "hosted")
            #endif
            break
        }
    }

    #if DEBUG || LOOM_BENCH
    private func noteCompactHosted(_ key: Int, _ reason: String) {
        guard let item = rowItem?(key), ChatLoomHistoryList.isCompactMessageRow(item) else { return }
        compactHosted["\(reason):\(type(of: item))", default: 0] += 1
    }

    var compactHostedCount: Int { compactHosted.values.reduce(0, +) }

    var compactHostedReport: String {
        compactHosted.keys.sorted().map { "\($0)=\(compactHosted[$0] ?? 0)" }.joined(separator: ",")
    }
    #endif

    private func uncommit(_ lease: Lease) {
        let key = lease.presentation.key
        stale.remove(key)
        rejected.remove(key)
        if let row = lease.decision.registration {
            committedEntries -= row.registrations.count
            committedCost -= row.cost
        }
    }

    private func prepare(_ candidate: Candidate, for presentation: Presentation, palette: Int) -> Decision {
        rejection = ""
        let key = presentation.key
        if measures { attempts[key, default: 0] += 1 }
        switch candidate {
        case .hosted:
            rejection = "candidate"
            return .hosted
        case .staleWidth:
            return .staleWidth
        case let .hostedBackdrop(identity, baseColor, width, backdrop):
            guard let hosted = ChatLoomHostedBackdrop(identity: identity, baseColor: baseColor, revision: presentation.revision, width: width,
                                                       backdrop: backdrop, images: images) else { return .hosted }
            return .hostedBackdrop(hosted)
        case let .unsupportedWarning(artwork):
            return artwork.admit(images: images).map { .drawn($0) } ?? .hosted
        case let .service(row):
            guard acceptsService(row) else { return .hosted }
            nextRegistration += 1
            switch row.admit(key: key, revision: presentation.revision, prefix: "\(scope)/\(key).\(nextRegistration)", palette: palette, owner: self,
                             remainingEntries: committedEntryLimit - committedEntries, remainingCost: committedCostLimit - committedCost) {
            case let .registered(registered): return .drawn(registered)
            case .textRejected: return .capacityRejected
            default: return .hosted
            }
        case let .card(row):
            guard acceptsCard(row) else { return .hosted }
            nextRegistration += 1
            switch row.admit(key: key, revision: presentation.revision, prefix: "\(scope)/\(key).\(nextRegistration)", palette: palette, owner: self,
                             remainingEntries: committedEntryLimit - committedEntries, remainingCost: committedCostLimit - committedCost) {
            case let .registered(registered): return .drawn(registered)
            case .textRejected: return .capacityRejected
            default: return .hosted
            }
        case let .audio(audio):
            guard admits(audio.families, key: key) else {
                if measures { familyRejects += 1 }
                rejection = "family"
                return .hosted
            }
            nextRegistration += 1
            switch audio.admit(key: key, prefix: "\(scope)/\(key).\(nextRegistration)", palette: palette, registry: registry, images: images, shape: shape,
                               remainingEntries: committedEntryLimit - committedEntries, remainingCost: committedCostLimit - committedCost) {
            case let .registered(row):
                if measures { admissions += 1 }
                return .drawn(row)
            case .textRejected:
                if measures { textRejects += 1 }
                rejection = "text"
                return .capacityRejected
            case .unsupported:
                if measures { unsupportedRejects += 1 }
                rejection = "unsupported"
                return .hosted
            default:
                return .hosted
            }
        case let .bubble(bubble):
            guard admits(bubble.families, key: key) else {
                if measures { familyRejects += 1 }
                rejection = "family"
                return .hosted
            }
            nextRegistration += 1
            let snapshot = capturesVerificationGeometry ? ChatLoomTextBubble.VerificationSnapshot(bubble) : nil
            switch bubble.admit(key: key, prefix: "\(scope)/\(key).\(nextRegistration)", palette: palette, registry: registry,
                                images: images, shape: shape, remainingEntries: committedEntryLimit - committedEntries,
                                remainingCost: committedCostLimit - committedCost, verificationSnapshot: snapshot,
                                observeAdmission: measures ? recordPhysicalPeak : nil) {
            case let .registered(row):
                if measures { admissions += 1 }
                return .drawn(row)
            case .textRejected:
                if measures { textRejects += 1 }
                rejection = "text"
                return .capacityRejected
            case .generationRejected:
                if measures { generationRejects += 1 }
                rejection = "generation"
            case .imagesRejected:
                if measures { imageRejects += 1 }
                rejection = "images"
            case .unsupported:
                if measures { unsupportedRejects += 1 }
                rejection = "unsupported"
            }
            return .hosted
        case let .visual(bubble):
            guard admits(bubble.families, key: key) else {
                if measures { familyRejects += 1 }
                rejection = "family"
                return .hosted
            }
            nextRegistration += 1
            switch bubble.admit(key: key, prefix: "\(scope)/\(key).\(nextRegistration)", palette: palette, registry: registry,
                                images: images, shape: shape, store: visual, remainingEntries: committedEntryLimit - committedEntries,
                                remainingCost: committedCostLimit - committedCost, observeAdmission: measures ? recordPhysicalPeak : nil) {
            case let .registered(row):
                if measures { admissions += 1 }
                return .drawn(row)
            case .textRejected:
                if measures { textRejects += 1 }
                rejection = "text"
                return .capacityRejected
            case .generationRejected:
                if measures { generationRejects += 1 }
                rejection = "generation"
            case .imagesRejected:
                if measures { imageRejects += 1 }
                rejection = "images"
            case .unsupported:
                if measures { unsupportedRejects += 1 }
                rejection = "unsupported"
            }
            return .hosted
        case let .sticker(sticker):
            guard admits(sticker.families, key: key) else {
                if measures { familyRejects += 1 }
                rejection = "family"
                return .hosted
            }
            nextRegistration += 1
            switch sticker.admit(key: key, prefix: "\(scope)/\(key).\(nextRegistration)", palette: palette, registry: registry, images: images,
                                 remainingEntries: committedEntryLimit - committedEntries, remainingCost: committedCostLimit - committedCost,
                                 observeAdmission: measures ? recordPhysicalPeak : nil, staticItem: rowItem?(key) as? ChatCompactStickerItem) {
            case let .registered(row):
                if measures { admissions += 1 }
                return .drawn(row)
            case .textRejected:
                if measures { textRejects += 1 }
                rejection = "text"
                return .capacityRejected
            case .generationRejected:
                if measures { generationRejects += 1 }
                rejection = "generation"
            case .imagesRejected:
                if measures { imageRejects += 1 }
                rejection = "images"
            case .unsupported:
                if measures { unsupportedRejects += 1 }
                rejection = "unsupported"
            }
            return .hosted
        }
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
