import Cocoa
import ColorPalette
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import ObjcUtils
import Postbox
import PremiumStatusUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TGUIKit
import ThemeSettings

public enum AvatarConstructorTarget {
    case avatar
    case peer(PeerId)
}

enum AvatarConstructorBackground {
    case gradient([NSColor])
    case pattern(Wallpaper, ColorPalette)
}

final class AvatarConstructorLoomLibrary {
    private static let premiumPreviewWidth: CGFloat = 540
    private let context: any AccountContextProtocol
    private let target: AvatarConstructorTarget
    private let videoSignal: (MediaObjectToAvatar) -> Void
    private var backgrounds: [String: AvatarConstructorBackground] = [:]
    private let gradients: [(id: String, colors: [NSColor])]
    private var files: [String: TelegramMediaFile] = [:]
    private var pickers: [String: ViewController] = [:]
    private var pickerChanged: [String: (Value) -> Void] = [:]
    private let wallpapers: Signal<[TelegramWallpaper], NoError>
    private let emojies: Signal<LoadedStickerPack, NoError>
    let images: AvatarPatternLoomImages
    private let premiumPreview: StickerPremiumPreview

    init(context: any AccountContextProtocol, target: AvatarConstructorTarget, wallpapers: Signal<[TelegramWallpaper], NoError>? = nil, emojies: Signal<LoadedStickerPack, NoError>? = nil, videoSignal: @escaping (MediaObjectToAvatar) -> Void) {
        self.context = context
        self.target = target
        self.videoSignal = videoSignal
        self.wallpapers = wallpapers ?? context.engine.themes.wallpapers()
        self.emojies = emojies ?? context.engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false)
        self.premiumPreview = StickerPremiumPreview(account: context.account)
        self.images = AvatarPatternLoomImages(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        self.gradients = (0 ..< 7).map { index in
            let colors = dayClassicPalette.peerColors(index)
            return (id: "g\(index)", colors: [colors.top, colors.bottom])
        }
        for gradient in gradients {
            backgrounds[gradient.id] = .gradient(gradient.colors)
        }
    }

    static func make(context: any AccountContextProtocol, target: AvatarConstructorTarget, wallpapers: Signal<[TelegramWallpaper], NoError>? = nil, emojies: Signal<LoadedStickerPack, NoError>? = nil, videoSignal: @escaping (MediaObjectToAvatar) -> Void) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, layers: LoomHostedLayerFactory, images: LoomImageSource) {
        let model = AvatarConstructorLoomLibrary(context: context, target: target, wallpapers: wallpapers, emojies: emojies, videoSignal: videoSignal)
        return (model.libraries, model.media, model.layers, model.images)
    }

    var libraries: LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.avatarConstructor])
        libraries.implementSource("avatarConstructor.state") { [self] _, _, update in
            observe(update)
        }
        libraries.implementAction("avatarConstructor.set") { [weak self] args, _ in
            guard let self, args.count >= 6 else { return }
            self.set(file: args[0].text, color: args[1].text, text: args[2].text, zoom: CGFloat(args[3].asDouble ?? 1), offset: NSMakePoint(CGFloat(args[4].asDouble ?? 0), CGFloat(args[5].asDouble ?? 0)))
        }
        libraries.implementAction("avatarConstructor.premiumBoarding") { [weak self] _, _ in
            guard let context = self?.context else { return }
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumStickers, false, nil, nil))
        }
        return libraries
    }

    var media: LoomNativeControlFactory {
        { [weak self] element, changed in
            guard let self else { return nil }
            let name = element.style.image
            guard name.hasPrefix("avatarConstructor:") else { return nil }
            let kind = name.dropFirst("avatarConstructor:".count)
            switch kind {
            case "preview":
                return AvatarConstructorPreviewControl(model: self, changed: changed)
            case "emojis", "stickers":
                guard let picker = self.picker(String(kind)) else { return nil }
                self.pickerChanged[String(kind)] = changed
                return AvatarConstructorPickerControl(picker.view)
            default:
                return nil
            }
        }
    }

    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            self?.premiumPreview.hostedLayer(for: element)
        }
    }

    var account: any AccountContextProtocol {
        context
    }

    func background(_ id: String) -> AvatarConstructorBackground? {
        backgrounds[id]
    }

    func file(_ key: String) -> TelegramMediaFile? {
        files[key]
    }

    private func register(_ file: TelegramMediaFile) -> String {
        let key = "\(file.fileId.namespace):\(file.fileId.id)"
        files[key] = file
        return key
    }

    private func picker(_ kind: String) -> ViewController? {
        if let picker = pickers[kind] {
            return picker
        }
        let select: (TelegramMediaFile) -> Void = { [weak self] file in
            self?.send(kind, event: "pick", file: file)
        }
        let premium: (TelegramMediaFile, NSView) -> Void = { [weak self] file, _ in
            self?.send(kind, event: "premium", file: file)
        }
        let picker: ViewController?
        if kind == "emojis" {
            picker = AppActions.perform(.avatarEditorMakeEmojiPicker, context, (select, premium)) ?? nil
        } else {
            picker = AppActions.perform(.avatarEditorMakeStickerPicker, context, (select, premium)) ?? nil
        }
        guard let picker else { return nil }
        picker.loadViewIfNeeded()
        pickers[kind] = picker
        return picker
    }

    private func send(_ kind: String, event: String, file: TelegramMediaFile) {
        let key = register(file)
        var fields: [String: Value] = [:]
        fields["event"] = .string(event)
        fields["file"] = .string(key)
        if event == "premium" {
            fields["preview"] = premiumPreview.record(file: file, width: Self.premiumPreviewWidth, dark: theme.colors.isDark)
        }
        pickerChanged[kind]?(.record(fields))
    }

    private func observe(_ update: @escaping (Value) -> Void) -> () -> Void {
        update(record(ready: false, letters: "", emoji: nil, sticker: nil, patterns: []))

        let context = self.context
        let emojies = self.emojies
        let stickers = context.account.postbox.itemCollectionsView(orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudRecentStickers, Namespaces.OrderedItemList.CloudSavedStickers], namespaces: [Namespaces.ItemCollection.CloudStickerPacks], aroundIndex: nil, count: 1)
        let wallpapers = self.wallpapers |> map { wallpapers -> [Wallpaper] in
            return wallpapers.compactMap { wallpaper in
                switch wallpaper {
                case let .file(file):
                    return file.isPattern ? Wallpaper(wallpaper) : nil
                default:
                    return nil
                }
            }
        }
        let peerId: PeerId
        switch target {
        case .avatar:
            peerId = context.peerId
        case let .peer(id):
            peerId = id
        }
        let peer = context.account.postbox.loadedPeerWithId(peerId)

        let disposable = (combineLatest(wallpapers, emojies, peer, stickers) |> deliverOnMainQueue).start(next: { [weak self] wallpapers, pack, peer, stickers in
            guard let self else { return }
            guard case let .result(_, items, _) = pack else { return }
            let emojiFiles = items.map { $0.file._parse() }
            let emoji = emojiFiles.first(where: { $0.stickerText == "🤖" }) ?? emojiFiles.first
            let saved = stickers.orderedItemListsViews[1].items.compactMap {
                $0.contents.get(SavedStickerItem.self)?.file._parse()
            }.first
            let recent = stickers.orderedItemListsViews[0].items.compactMap {
                $0.contents.get(RecentMediaItem.self)?.media._parse()
            }.first
            let first = (stickers.entries.first?.item as? StickerPackItem)?.file._parse()
            let sticker = saved ?? recent ?? first
            let colored = wallpapers.filter { !$0.settings.colors.isEmpty }
            let patterns = colored.map { (wallpaper: $0, palette: dayClassicPalette) } + colored.map { (wallpaper: $0, palette: nightAccentPalette) }
            update(self.record(ready: true, letters: peer.displayLetters.joined(), emoji: emoji.map(self.register), sticker: sticker.map(self.register), patterns: patterns))
        })
        return {
            disposable.dispose()
        }
    }

    private func record(ready: Bool, letters: String, emoji: String?, sticker: String?, patterns: [(wallpaper: Wallpaper, palette: ColorPalette)]) -> Value {
        var patternIds: [Value] = []
        var seen = Set<String>()
        for pattern in patterns {
            let id = patternId(pattern.wallpaper, palette: pattern.palette)
            guard seen.insert(id).inserted else { continue }
            backgrounds[id] = .pattern(pattern.wallpaper, pattern.palette)
            let image = images.register(id, wallpaper: pattern.wallpaper, palette: pattern.palette)
            patternIds.append(.record(["id": .string(id), "image": .string(image)]))
        }
        return .record([
            "ready": .bool(ready),
            "letters": .string(letters),
            "emoji": emoji.map { .string($0) } ?? .null,
            "sticker": sticker.map { .string($0) } ?? .null,
            "gradients": .list(gradients.map { gradient in
                .record(["id": .string(gradient.id), "colors": .list(gradient.colors.map { .string(Self.hex($0)) })])
            }),
            "patterns": .list(patternIds),
        ])
    }

    static func hex(_ color: NSColor) -> String {
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        let component: (CGFloat) -> Int = { Int(max(0, min(255, ($0 * 255).rounded()))) }
        return String(format: "#%02X%02X%02X", component(rgb.redComponent), component(rgb.greenComponent), component(rgb.blueComponent))
    }

    private func patternId(_ wallpaper: Wallpaper, palette: ColorPalette) -> String {
        let suffix = palette.isDark ? "n" : "d"
        switch wallpaper {
        case let .file(slug, file, _, _, _):
            return "p\(file.fileId.id)-\(slug)-\(suffix)"
        default:
            return "p-\(suffix)"
        }
    }

    private func set(file key: String, color: String, text: String, zoom: CGFloat, offset: NSPoint) {
        let background: MediaObjectToAvatar.Object.Background
        switch backgrounds[color] ?? backgrounds["g1"] {
        case let .gradient(colors):
            background = .colors(colors)
        case let .pattern(wallpaper, palette):
            background = .pattern(wallpaper, palette)
        case .none:
            return
        }
        let source: MediaObjectToAvatar.Object.Foreground.Source
        if let file = files[key] {
            if file.isAnimated && file.isVideo {
                source = .gif(file)
            } else if file.isVideoSticker || file.isAnimatedSticker || file.isVideoEmoji {
                source = .animated(file)
            } else {
                source = .sticker(file)
            }
        } else {
            source = .emoji(text, NSColor(0xffffff))
        }
        let object = MediaObjectToAvatar(context: context, object: .init(foreground: .init(type: source, zoom: mappingRange(zoom, 0, 1, 0.5, 0.8), offset: offset), background: background))
        videoSignal(object)
    }
}

private final class AvatarConstructorPickerView: View {
    override func layout() {
        super.layout()
        for subview in subviews {
            subview.frame = bounds
        }
    }
}

private final class AvatarConstructorPickerControl: LoomNativeControl {
    let view: NSView
    private let container = AvatarConstructorPickerView(frame: .zero)

    init(_ content: NSView) {
        view = container
        container.addSubview(content)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        container.needsLayout = true
    }
}

private final class AvatarConstructorPreviewControl: LoomNativeControl {
    let view: NSView
    private let preview = AvatarConstructorPreviewView(frame: NSMakeRect(0, 0, 150, 150))

    init(model: AvatarConstructorLoomLibrary, changed: @escaping (Value) -> Void) {
        view = preview
        preview.model = model
        preview.changed = changed
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard case let .record(data) = element.style.steps else { return }
        preview.apply(
            background: data["bg"]?.text ?? "",
            file: data["file"]?.asString,
            text: data["text"]?.asString,
            zoom: CGFloat(data["zoom"]?.asDouble ?? 1),
            offset: NSMakePoint(CGFloat(data["x"]?.asDouble ?? 0), CGFloat(data["y"]?.asDouble ?? 0)),
            animated: animated
        )
    }
}

private final class AvatarConstructorMonogramView: Control {
    private static let document = try? LoomScreenSource.bundled(id: "avatar.constructor.monogram", bundle: .module).bundledDocument()

    private let loom: LoomView
    private let spokenText: String?

    init?(text: String) {
        let attributed = NSAttributedString.initialize(string: text, color: .white, font: .avatar(80))
        guard let document = Self.document,
              let layout = TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: .natural) else {
            return nil
        }
        let spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(attributed))
        spokenText = spoken.isEmpty ? nil : spoken
        let theme = LoomTheme.light
        let hostText = LoomHostText(limit: 1)
        let generation = hostText.register("label", layout.withPaletteIdentity(theme.identity))
        let content: Value = .list([.record(["text": .string(text), "host": .string("label"), "gen": .int(Int(generation))])])
        let frame = CGRect(origin: .zero, size: layout.size)
        loom = LoomView(document: document, theme: theme, initialState: [
            "content": content,
            "smooth": .bool(System.backingScale == 1),
        ], frame: frame, trust: .app, hostTextRegistry: hostText)
        super.init(frame: frame)
        userInteractionEnabled = false
        clipsToBounds = false
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.clipsToBounds = false
        addSubview(loom)
    }

    required init(frame frameRect: NSRect) { fatalError("init(frame:) has not been implemented") }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loom.runtime.set("smooth", .bool(backingScaleFactor == 1))
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        loom.runtime.set("smooth", .bool(backingScaleFactor == 1))
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spokenText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}

private final class AvatarConstructorPreviewView: View {
    weak var model: AvatarConstructorLoomLibrary?
    var changed: ((Value) -> Void)?

    private var backgroundColorView: ImageView?
    private var backgroundPatternView: TransformImageView?
    private var foregroundView: AvatarStickerPreviewView?
    private var foregroundTextView: AvatarConstructorMonogramView?
    private var previousFile: TelegramMediaFile?
    private var previousText: String?
    private var previousBackground: String?
    private var zoom: CGFloat = 1
    private var offset: NSPoint = .zero
    private var startPoint: CGPoint?
    private var startOffset: CGPoint?
    private var isFirst = true

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.cornerRadius = frameRect.height / 2
        backgroundColor = theme.colors.listBackground
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func cursorUpdate(with event: NSEvent) {
        super.cursorUpdate(with: event)
        NSCursor.pointingHand.set()
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        isFirst = true
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        startPoint = nil
        if event.clickCount == 2 {
            changed?(.record(["x": .double(0), "y": .double(0)]))
        }
        super.mouseUp(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        let currentPoint = convert(event.locationInWindow, from: nil)
        guard let startPoint else { return }
        let gap = NSMakePoint(currentPoint.x - startPoint.x, currentPoint.y - startPoint.y)
        move(gap, isFirst)
        isFirst = false
        super.mouseDragged(with: event)
    }

    private func move(_ point: NSPoint, _ isFirst: Bool) {
        if isFirst {
            startOffset = offset
        }
        guard let foregroundView, let startOffset else { return }
        let rect = foregroundView.centerFrame()
        guard rect.minX > 0, rect.minY > 0 else { return }
        let updated = NSMakePoint(startOffset.x + point.x / rect.minX, startOffset.y + point.y / rect.minY)
        changed?(.record(["x": .double(Double(updated.x)), "y": .double(Double(updated.y))]))
    }

    func apply(background: String, file key: String?, text: String?, zoom: CGFloat, offset: NSPoint, animated: Bool) {
        backgroundColor = theme.colors.listBackground
        self.zoom = zoom
        self.offset = offset
        if previousBackground != background, let model, let value = model.background(background) {
            previousBackground = background
            applyBackground(value, account: model.account.account, animated: animated)
        }
        applyForeground(key.flatMap { model?.file($0) }, text: text, animated: animated)
    }

    private func applyForeground(_ file: TelegramMediaFile?, text: String?, animated: Bool) {
        if let text {
            if let view = foregroundView {
                performSubviewRemoval(view, animated: animated, scale: true)
                foregroundView = nil
            }
            if previousText != text {
                if let view = foregroundTextView {
                    performSubviewRemoval(view, animated: animated, scale: true)
                    foregroundTextView = nil
                }
                if let textView = AvatarConstructorMonogramView(text: text) {
                    addSubview(textView)
                    textView.center()
                    textView.frame.origin.y += 4
                    foregroundTextView = textView
                    if animated {
                        textView.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                        textView.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.2)
                    }
                }
            }
        } else {
            if let view = foregroundTextView {
                performSubviewRemoval(view, animated: animated, scale: true)
                foregroundTextView = nil
            }
            if let file, previousFile != file, let model {
                if let view = foregroundView {
                    performSubviewRemoval(view, animated: animated, scale: true)
                    foregroundView = nil
                }
                let size = file.dimensions?.size.aspectFitted(NSMakeSize(120, 120)) ?? NSMakeSize(120, 120)
                if let view = AppActions.perform(.avatarEditorMakeStickerPreviewView, model.account, size.bounds) {
                    view.updateSticker(file: file, size: view.frame.size, context: model.account)
                    addSubview(view)
                    foregroundView = view
                    if animated {
                        view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                        view.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.2)
                    }
                }
            } else if file == nil, let view = foregroundView {
                performSubviewRemoval(view, animated: animated, scale: true)
                foregroundView = nil
            }
        }
        previousText = text
        previousFile = file
        layoutForeground()
    }

    private func layoutForeground() {
        let scale = CGFloat(truncate(double: Double(mappingRange(zoom, 0, 1, 0.5, 1)), places: 2))
        if let foregroundView {
            var frame = foregroundView.centerFrame()
            frame.origin.x += offset.x * frame.origin.x
            frame.origin.y += offset.y * frame.origin.y
            foregroundView.frame = frame
            foregroundView.layer?.transform = transform(scale, rect: foregroundView.bounds)
        }
        if let foregroundTextView {
            var center = foregroundTextView.centerFrame()
            center.origin.y += 4
            foregroundTextView.setFrameOrigin(center.origin)
            foregroundTextView.layer?.transform = transform(scale, rect: foregroundTextView.bounds)
        }
    }

    private func transform(_ scale: CGFloat, rect: NSRect) -> CATransform3D {
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, rect.width / 2, rect.height / 2, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        transform = CATransform3DTranslate(transform, -(rect.width / 2), -(rect.height / 2), 0)
        return transform
    }

    private func applyBackground(_ background: AvatarConstructorBackground, account: Account, animated: Bool) {
        switch background {
        case let .gradient(colors):
            if let view = backgroundPatternView {
                performSubviewRemoval(view, animated: animated)
                backgroundPatternView = nil
            }
            let current: ImageView
            if let view = backgroundColorView {
                current = view
            } else {
                current = ImageView(frame: bounds)
                current.isAccessibilityDecorative = true
                backgroundColorView = current
                addSubview(current, positioned: .below, relativeTo: foregroundView ?? foregroundTextView)
            }
            current.animates = animated
            current.image = generateImage(current.frame.size, contextGenerator: { size, ctx in
                ctx.clear(size.bounds)
                let imageRect = size.bounds
                if colors.count == 1, let color = colors.first {
                    ctx.setFillColor(color.cgColor)
                    ctx.fill(imageRect)
                } else if let gradient = CGGradient.evenlySpaced(colors) {
                    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: imageRect.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
            })
        case let .pattern(wallpaper, palette):
            if let view = backgroundColorView {
                performSubviewRemoval(view, animated: animated)
                backgroundColorView = nil
            }
            let current: TransformImageView
            if let view = backgroundPatternView {
                current = view
            } else {
                current = TransformImageView(frame: bounds)
                backgroundPatternView = current
                addSubview(current, positioned: .below, relativeTo: foregroundView ?? foregroundTextView)
            }
            let colors = wallpaper.settings.colors.compactMap { NSColor($0) }
            let emptyColor: TransformImageEmptyColor
            if colors.count > 1 {
                let colors = colors.map {
                    return $0.withAlphaComponent($0.alpha == 0 ? 0.5 : $0.alpha)
                }
                emptyColor = .gradient(colors: colors, intensity: colors.first!.alpha, rotation: nil)
            } else if let color = colors.first {
                emptyColor = .color(color)
            } else {
                emptyColor = .color(NSColor(rgb: 0xd6e2ee, alpha: 0.5))
            }
            let arguments = TransformImageArguments(corners: ImageCorners(radius: 0), imageSize: wallpaper.dimensions.aspectFilled(NSMakeSize(300, 300)), boundingSize: current.frame.size, intrinsicInsets: NSEdgeInsets(), emptyColor: emptyColor)
            current.set(arguments: arguments)
            guard case let .file(_, file, _, _, _) = wallpaper else { return }
            var representations: [TelegramMediaImageRepresentation] = []
            if let dimensions = file.dimensions {
                representations.append(TelegramMediaImageRepresentation(dimensions: dimensions, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            } else {
                representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(current.frame.size), resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            }
            let updateImageSignal = chatWallpaper(account: account, representations: representations, file: file, mode: .thumbnail, isPattern: true, autoFetchFullSize: true, scale: backingScaleFactor, isBlurred: false, synchronousLoad: false, drawPatternOnly: false, palette: palette)
            current.setSignal(signal: cachedMedia(media: file, arguments: arguments, scale: backingScaleFactor), clearInstantly: false)
            if !current.isFullyLoaded {
                current.setSignal(updateImageSignal, animate: true, cacheImage: { result in
                    cacheMedia(result, media: file, arguments: arguments, scale: System.backingScale)
                })
            }
        }
    }

    override func layout() {
        super.layout()
        backgroundColorView?.frame = bounds
        backgroundPatternView?.frame = bounds
        layoutForeground()
    }
}
