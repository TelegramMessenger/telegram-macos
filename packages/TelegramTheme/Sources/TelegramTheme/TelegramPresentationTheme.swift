import ImageDecodeXPC
import Strings
import Cocoa
import Svg
import ObjcUtils
import LoomAppKit; import PlatformLoom; import Colors; import ColorEquality; import FoundationUtils
import TelegramCore
import InAppSettings
import SwiftSignalKit
import Postbox
import TelegramIconsTheme
import ColorPalette
import ThemeSettings
import LoomUI

private var _presentationTheme: Atomic<PresentationTheme> = Atomic(value: defaultPresentation)
private let presentationThemeUpdates = ValuePipe<PresentationTheme>()
public var presentationThemeSignal: Signal<PresentationTheme, NoError> { presentationThemeUpdates.signal() }
private func defaultPresentationImage(_ image: NSImage?) -> NSImage {
    if let image { return image }
    let image = NSImage(size: NSSize(width: 1, height: 1))
    image.lockFocus(); NSColor.clear.setFill(); NSRect(x: 0, y: 0, width: 1, height: 1).fill(); image.unlockFocus()
    return image
}
private let defaultPresentation = PresentationTheme(colors: whitePalette, search: SearchTheme(.grayBackground, defaultPresentationImage(LoomImageNames.named("Icon_SearchField")).precomposed(), defaultPresentationImage(LoomImageNames.named("Icon_SearchClear")).precomposed(), { localizedString("SearchField.Search") }, .text, .grayText), inputTheme: .init(quote: .init(foreground: .init(main: NSColor.accent), icon: defaultPresentationImage(LoomImageNames.named("Icon_Quote")), collapse: defaultPresentationImage(LoomImageNames.named("Icon_Quote_Collapse")), expand: defaultPresentationImage(LoomImageNames.named("Icon_Quote_Expand"))), indicatorColor: NSColor.accent, backgroundColor: NSColor.grayBackground, selectingColor: NSColor.selectText, textColor: NSColor.textColor, accentColor: NSColor.accent, grayTextColor: NSColor.grayText, fontSize: 13))
public var presentation: PresentationTheme { _presentationTheme.with { $0 } }
public func updateTheme(_ theme: PresentationTheme) {
    assert(Thread.isMainThread)
    _ = _presentationTheme.swap(theme)
    LoomFontFamily.current = theme.fonts
    ContentFilter.current = theme.contentFilter
    InputViewTheme.current = theme.inputTheme
    LoomView.defaultBackgroundColor = { presentation.colors.background.cgColor }
    LoomView.defaultListBackgroundColor = { presentation.colors.listBackground.cgColor }
    CGContext.applyContentFilter = { ctx in
        if let data = ctx.data, !presentation.contentFilter.isIdentity {
            presentation.contentFilter.apply(data, width: ctx.width, height: ctx.height, bytesPerRow: ctx.bytesPerRow, bitsPerPixel: ctx.bitsPerPixel, bitsPerComponent: ctx.bitsPerComponent, bitmapInfo: ctx.bitmapInfo)
        }
    }
    presentationThemeUpdates.putNext(theme)
}
open class PresentationTheme: ValueEquatable {
    public let colors: ColorPalette
    public let search: SearchTheme
    public let inputTheme: InputViewTheme
    public let contentFilter: ContentFilter
    public let fonts: LoomFontFamily
    public init(colors: ColorPalette, search: SearchTheme, inputTheme: InputViewTheme, contentFilter: ContentFilter = .none, fonts: LoomFontFamily = .system) {
        self.colors = colors; self.search = search; self.inputTheme = inputTheme; self.contentFilter = contentFilter; self.fonts = fonts
    }
    public static var current: PresentationTheme { presentation }
    public func isValueEqual(to rhs: PresentationTheme) -> Bool { isEqual(rhs) }
    open func isEqual(_ other: PresentationTheme) -> Bool { self === other }
}
public extension PresentationTheme { var appearance: NSAppearance { colors.appearance } }
extension ColorPalette: PlatformSurfacePalette {
    public var lightBackground: NSColor { whitePalette.background }
    public var darkBackground: NSColor { darkPalette.background }
    public var usesPlainMaterial: Bool { name == systemPalette.name || name == whitePalette.name }
}
public protocol AppearanceViewProtocol: LoomAppearanceView { func updateLocalizationAndTheme(theme: PresentationTheme) }
public extension AppearanceViewProtocol {
    func applyAppearance(_ theme: AnyObject) { if let theme = theme as? PresentationTheme { updateLocalizationAndTheme(theme: theme) } }
}
extension View: AppearanceViewProtocol { public func updateLocalizationAndTheme(theme: PresentationTheme) { applyAppearance(theme) } }
public extension LoomScreenHost { func updateLocalizationAndTheme(theme: PresentationTheme) { applyAppearance(theme) } }

public final class TelegramTabBarTheme { init() {} }
public final class TelegramChatListTheme {
    public let activeDraggingBackgroundColor: NSColor
    public let contextMenuBackgroundColor: NSColor
    public let grayTextColor: NSColor
    public let peerTextColor: NSColor
    public let badgeMutedBackgroundColor: NSColor
    init(palette: ColorPalette) {
        activeDraggingBackgroundColor = palette.border; contextMenuBackgroundColor = palette.background
        grayTextColor = palette.grayText; peerTextColor = palette.text; badgeMutedBackgroundColor = palette.badgeMuted
    }
}
extension WallpaperSettings {
    public func withUpdatedColor(_ color: UInt32?) -> WallpaperSettings { WallpaperSettings(blur: blur, motion: motion, colors: color != nil ? [color!] : [], intensity: intensity) }
}
public func getAverageColor(_ image: NSImage) -> NSColor {
    let size = CGSize(width: 1, height: 1)
    let context = CGContext.bitmap(size: size, scale: 1, clear: false)
    context.withFlippedContext({ [weak image] context in if let image { context.draw(image.cgImage(forProposedRect: nil, context: nil, hints: nil)!, in: size.bounds) } })
    return serviceTint(context.colorAt(.zero))
}
public func getAverageColor(_ color: NSColor) -> NSColor { serviceTint(color.usingColorSpaceName(.deviceRGB)!) }
private func serviceTint(_ color: NSColor) -> NSColor {
    var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
    color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
    return NSColor(hue: hue, saturation: min(1, saturation + 0.1 + 0.1 * (1 - saturation)), brightness: max(0, brightness * 0.65), alpha: 0.5)
}
func blendedThemeServiceTint(_ colors: [NSColor]) -> NSColor { getAverageColor(colors.reduce(colors.first!) { $0.blended(withFraction: 0.5, of: $1)! }) }

public func backgroundExists(_ wallpaper: Wallpaper, palette: ColorPalette) -> Bool {
    #if !SHARE
    switch wallpaper {
    case .builtin, .color, .gradient, .none, .emoticon:
        return true
    case let .image(representations, settings):
        guard let resource = largestImageRepresentation(representations)?.resource else { return false }
        return FileManager.default.fileExists(atPath: wallpaperPath(resource, palette: palette, settings: settings))
    case let .file(_, file, settings, _, gift):
        return FileManager.default.fileExists(atPath: wallpaperPath(file.resource, palette: palette, settings: settings, gift: gift))
    case let .custom(representation, blurred):
        return FileManager.default.fileExists(atPath: wallpaperPath(representation.resource, palette: palette, settings: WallpaperSettings(blur: blurred)))
    }
    #else
    return false
    #endif
}

public func generateBackgroundMode(_ wallpaper: Wallpaper, palette: ColorPalette, maxSize: NSSize = NSMakeSize(1040, 1580), emoticonThemes: [(ChatTheme, TelegramPresentationTheme)], scaleFactor: CGFloat = System.backingScale) -> TableBackgroundMode {
    return decodedBackgroundMode(wallpaper, palette: palette, maxSize: maxSize, emoticonThemes: emoticonThemes, scaleFactor: scaleFactor) ?? fallbackBackgroundMode(palette)
}

private func fallbackBackgroundMode(_ palette: ColorPalette) -> TableBackgroundMode {
    #if !SHARE
    return TelegramPresentationTheme.defaultBackground(palette)
    #else
    return .plain
    #endif
}

private var wallpaperRefreshScheduled = false

private func refreshDecodedWallpaper() {
    precondition(Thread.isMainThread)
    guard !wallpaperRefreshScheduled else { return }
    wallpaperRefreshScheduled = true
    DispatchQueue.main.async {
        wallpaperRefreshScheduled = false
        guard let current = PresentationTheme.current as? TelegramPresentationTheme else { return }
        let refreshed = current.withUpdatedBackgroundSize(current.backgroundSize)
        refreshed.advanceBackgroundRevision(from: current)
        telegramUpdateTheme(refreshed, animated: false)
    }
}

func decodedBackgroundMode(_ wallpaper: Wallpaper, palette: ColorPalette, maxSize: NSSize = NSMakeSize(1040, 1580), emoticonThemes: [(ChatTheme, TelegramPresentationTheme)], scaleFactor: CGFloat = System.backingScale, forThumbnail: Bool = false) -> TableBackgroundMode? {
    #if !SHARE
    func loadImage(_ resource: TelegramMediaResource, settings: WallpaperSettings, gift: StarGift.UniqueGift? = nil) -> NSImage? {
        let path = wallpaperPath(resource, palette: forThumbnail ? theme.colors : palette, settings: settings, gift: gift)
        let limit = max(maxSize.width, maxSize.height) * (forThumbnail ? System.backingScale : scaleFactor)
        guard (1...CGFloat(ImageDecodeLimits.maximumSide)).contains(limit), let data = MediaBoxContent.read(path: path),
              let image = isolatedCGImage(data: data, maxPixelSize: Int(limit), preservingSourceColorSpace: true, preservingSourceBitDepth: true) else { return nil }
        return NSImage(cgImage: image, size: image.size)
    }

    func loadBackground(_ resource: TelegramMediaResource, settings: WallpaperSettings, gift: StarGift.UniqueGift? = nil) -> TableBackgroundMode? {
        guard let image = loadImage(resource, settings: settings, gift: gift) else { return nil }
        return .background(image: image, intensity: settings.intensity, colors: settings.colors.map { NSColor(argb: $0) }, rotation: settings.rotation)
    }

    switch wallpaper {
    case .builtin:
        return TelegramPresentationTheme.defaultBackground(palette)
    case let .color(color):
        return .color(color: forThumbnail ? NSColor(argb: color).withAlphaComponent(1) : NSColor(color))
    case let .gradient(_, colors, rotation):
        return .gradient(colors: colors.map { NSColor(argb: $0).withAlphaComponent(1) }, rotation: rotation)
    case let .image(representations, settings):
        guard let resource = largestImageRepresentation(representations)?.resource else { return nil }
        return loadBackground(resource, settings: settings)
    case let .file(_, file, settings, _, gift):
        return loadBackground(file.resource, settings: settings, gift: forThumbnail ? nil : gift)
    case .none:
        return .color(color: forThumbnail ? palette.chatBackground : palette.listBackground)
    case let .custom(representation, blurred):
        guard let image = loadImage(representation.resource, settings: WallpaperSettings(blur: blurred)) else { return nil }
        return .background(image: image, intensity: nil, colors: nil, rotation: nil)
    case let .emoticon(emoticon):
        return emoticonThemes.first(where: { $0.0.id == emoticon.strippedEmoji })?.1.backgroundMode ?? .plain
    }
    #else
    return .plain
    #endif
}
#if !SHARE
private let builtinBackgroundLock = NSLock()
// The builtin wallpaper depends only on isDark (the dark variant is a palette-independent black overlay),
// so render it at most once per variant instead of re-parsing the SVG on every thumbnail/fallback call.
private final class WeakBuiltinBackground {
    weak var image: NSImage?
    init(_ image: NSImage) {
        self.image = image
    }
}
private var builtinBackgroundCache: [Bool: WeakBuiltinBackground] = [:]
private var builtinBackgroundHeld: [Bool: NSImage] = [:]
private var builtinBackgroundReleased: Set<Bool> = []

func purgeBuiltinBackgroundCache() {
    builtinBackgroundLock.lock()
    let released = builtinBackgroundHeld
    builtinBackgroundReleased.formUnion(released.keys)
    builtinBackgroundHeld.removeAll()
    builtinBackgroundLock.unlock()
    _ = released
}

public func releaseUnusedBuiltinBackground() {
    purgeBuiltinBackgroundCache()
}

public func restoreReleasedBuiltinBackground() {
    let isDark = theme.colors.isDark
    builtinBackgroundLock.lock()
    let released = builtinBackgroundReleased.contains(isDark)
    builtinBackgroundReleased.removeAll()
    builtinBackgroundLock.unlock()
    guard released else {
        return
    }
    DispatchQueue.global(qos: .utility).async {
        _ = builtinBackground(isDark: isDark)
    }
}

private func builtinBackground(isDark: Bool) -> NSImage? {
    builtinBackgroundLock.lock()
    if let cached = builtinBackgroundCache[isDark]?.image {
        builtinBackgroundHeld[isDark] = cached
        builtinBackgroundReleased.remove(isDark)
        builtinBackgroundLock.unlock()
        return cached
    }
    builtinBackgroundLock.unlock()
    guard let url = Bundle.main.url(forResource: "builtin-wallpaper-svg", withExtension: nil),
          let data = try? Data(contentsOf: url),
          let svg = TGGUnzipData(data, 8 * 1024 * 1024),
          var image = drawSvgImageNano(svg, NSMakeSize(400, 800), nil) else {
        return nil
    }
    if isDark {
        guard let pattern = image._cgImage else { return nil }
        image = generateDarkPatternMask(pattern, intensity: 0.5)._NSImage
    }
    builtinBackgroundLock.lock()
    builtinBackgroundCache[isDark] = WeakBuiltinBackground(image)
    builtinBackgroundHeld[isDark] = image
    builtinBackgroundReleased.remove(isDark)
    builtinBackgroundLock.unlock()
    return image
}
#endif
open class TelegramPresentationTheme : PresentationTheme {
    public let chatList:TelegramChatListTheme
    #if !SHARE
    public let chat: TelegramChatColors
    #endif
    public let cloudTheme: TelegramTheme?
    public let tabBar:TelegramTabBarTheme
    public let icons: TelegramIconsTheme
    public let bubbled: Bool
    public let wallpaper: ThemeWallpaper
    public let emoticonThemes: [(ChatTheme, TelegramPresentationTheme)]
    public let liquidGlass: Bool
    public let liteMode: LiteMode
    public let scaleFactor: CGFloat
    
    
    #if !SHARE
    public static func defaultBackground(_ palette: ColorPalette)-> TableBackgroundMode {
        let stops: [UInt32] = [0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884]
        guard let image = builtinBackground(isDark: palette.isDark) else {
            return palette.isDark ? .color(color: .black) : .gradient(colors: stops.map { NSColor(rgb: $0) }, rotation: nil)
        }
        return .background(image: image, intensity: nil, colors: stops.map { NSColor(argb: $0) }, rotation: nil)
    }
    #endif
    

   
    private lazy var _chatReadMarkServiceOverlayBubble1 = TelegramThemeHooks.shared.image(.iconMessageCheckMark1).precomposed(chatServiceItemTextColor)
    private lazy var _chatReadMarkServiceOverlayBubble2 = TelegramThemeHooks.shared.image(.iconMessageCheckmark2).precomposed(chatServiceItemTextColor)
    private lazy var _chatChannelViewsOverlayServiceBubble = TelegramThemeHooks.shared.image(.iconChannelViews).precomposed(chatServiceItemTextColor)
    private lazy var _chatDiceStakeOverlayServiceBubble = TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(chatServiceItemTextColor, zoom: 0.8)
    private lazy var _chat_comments_overlay = TelegramThemeHooks.shared.image(.iconChannelCommentsOverlay).precomposed(chatServiceItemTextColor)
    private lazy var _chat_toggle_selected = generateChatGroupToggleSelected(foregroundColor: colors.accentIcon, backgroundColor: colors.underSelectedColor)
    private lazy var _chat_toggle_unselected = generateChatGroupToggleUnselected(
        foregroundColor: chatBackground == chatServiceItemColor ? colors.grayIcon.withAlphaComponent(0.6) : chatServiceItemColor,
        backgroundColor: NSColor.black.withAlphaComponent(0.05)
    )

    open var chatReadMarkServiceOverlayBubble1: CGImage { _chatReadMarkServiceOverlayBubble1 }
    open var chatReadMarkServiceOverlayBubble2: CGImage { _chatReadMarkServiceOverlayBubble2 }
    open var chatChannelViewsOverlayServiceBubble: CGImage { _chatChannelViewsOverlayServiceBubble }
    open var chatDiceStakeOverlayServiceBubble: CGImage { _chatDiceStakeOverlayServiceBubble }
    open var chat_comments_overlay: CGImage { _chat_comments_overlay }
    open var chat_toggle_selected: CGImage { _chat_toggle_selected }
    open var chat_toggle_unselected: CGImage { _chat_toggle_unselected }

    open var blurServiceColor: NSColor {
        return NSColor.black.withAlphaComponent(colors.isDark ? 0.5 : 0.25)
    }
    
    private var _chatServiceItemColor: NSColor?
    open var chatServiceItemColor: NSColor {
        if let cached = _chatServiceItemColor { return cached }

        let resolved: NSColor
        switch bubbled ? backgroundMode : .plain {
        case let .background(image, _, colors, _):
            if let colors, !colors.isEmpty {
                let blended = NSColor.average(of: colors).withAlphaComponent(0.6)
                resolved = self.colors.isDark ? NSColor.average(of: [getAverageColor(image), getAverageColor(blended)]) : getAverageColor(blended)
            } else {
                resolved = getAverageColor(image)
            }
        case let .color(color):
            resolved = color
        case let .gradient(colors, _):
            resolved = blendedThemeServiceTint(colors)
        case let .tiled(image):
            resolved = getAverageColor(image)
        case .plain:
            resolved = colors.chatBackground
        }
        _chatServiceItemColor = resolved
        return resolved
    }

    private var _chatServiceItemTextColor: NSColor?
    open var chatServiceItemTextColor: NSColor {
        if let cached = _chatServiceItemTextColor { return cached }

        let resolved: NSColor
        switch bubbled ? backgroundMode : .plain {
        case .background:
            resolved = NSColor(rgb: 0xffffff)
        case let .color(color):
            resolved = color == colors.background ? colors.grayText : (chatServiceItemColor.usingColorSpace(.sRGB) ?? chatServiceItemColor).brightnessAdjustedColor
        case .plain:
            resolved = colors.grayText
        case .gradient, .tiled:
            resolved = (chatServiceItemColor.usingColorSpace(.sRGB) ?? chatServiceItemColor).brightnessAdjustedColor
        }
        _chatServiceItemTextColor = resolved
        return resolved
    }

    public let fontSize: CGFloat

    open var hasWallpaper: Bool {
        guard bubbled else { return false }
        switch wallpaper.wallpaper {
        case .color, .none:
            return false
        default:
            return true
        }
    }

    open var shouldBlurService: Bool { false }

    open var controllerBackgroundMode: TableBackgroundMode {
        if self.bubbled {
            return self.backgroundMode
        } else {
            return .color(color: colors.chatBackground)
        }
    }
    
    open var chatBackground: NSColor {
        return self.colors.chatBackground
    }
    
    // private(set): backgroundSize now drives the wallpaper decode resolution, so an external mutation would
    // blur the chat background (see withUpdatedBackgroundSize, which returns a copy instead of mutating).
    public private(set) var backgroundSize: NSSize = NSMakeSize(1040, 1580)
    
    private let backgroundModeLock = NSLock()
    private var _backgroundMode: TableBackgroundMode?
    private var provisionalBackground: TableBackgroundMode?
    private var backgroundLoading = false
    private var backgroundRetryAfter: TimeInterval = 0
    private var backgroundRevision: UInt64 = 0

    fileprivate func advanceBackgroundRevision(from theme: TelegramPresentationTheme) {
        self.backgroundRevision = theme.backgroundRevision &+ 1
    }

    private func inheritBackground(from source: TelegramPresentationTheme) {
        if case .emoticon = wallpaper.wallpaper { return }
        guard wallpaper.wallpaper == source.wallpaper.wallpaper, colors.isDark == source.colors.isDark else { return }
        source.backgroundModeLock.lock()
        let resolved = source._backgroundMode
        let visible = resolved ?? source.provisionalBackground
        source.backgroundModeLock.unlock()
        backgroundModeLock.lock()
        defer { backgroundModeLock.unlock() }
        guard _backgroundMode == nil else { return }
        if let resolved, colors == source.colors,
           backgroundSize.width * scaleFactor <= source.backgroundSize.width * source.scaleFactor,
           backgroundSize.height * scaleFactor <= source.backgroundSize.height * source.scaleFactor {
            _backgroundMode = resolved
            provisionalBackground = nil
        } else if provisionalBackground == nil {
            switch wallpaper.wallpaper {
            case .image, .file, .custom:
                provisionalBackground = visible
            default:
                break
            }
        }
    }

    public func withUpdatedWallpaper(_ wallpaper: ThemeWallpaper, retainingBackgroundFrom previous: TelegramPresentationTheme?) -> TelegramPresentationTheme {
        let result = withUpdatedWallpaper(wallpaper)
        if let previous { result.inheritBackground(from: previous) }
        return result
    }

    open var backgroundMode: TableBackgroundMode {
        backgroundModeLock.lock()
        if let value = _backgroundMode {
            backgroundModeLock.unlock()
            return value
        }
        backgroundModeLock.unlock()

        if case .emoticon = wallpaper.wallpaper {
        } else if let cached = cachedBackground(wallpaper.wallpaper, palette: colors, size: backgroundSize, scaleFactor: scaleFactor) {
            backgroundModeLock.lock()
            self._backgroundMode = cached
            self.provisionalBackground = nil
            backgroundModeLock.unlock()
            return cached
        }

        let needsDecode: Bool
        switch wallpaper.wallpaper {
        case .image, .file, .custom:
            needsDecode = true
        default:
            needsDecode = false
        }
        if needsDecode, Thread.isMainThread {
            backgroundModeLock.lock()
            let start = _backgroundMode == nil && !backgroundLoading && ProcessInfo.processInfo.systemUptime >= backgroundRetryAfter
            let visible = _backgroundMode ?? provisionalBackground
            if start { backgroundLoading = true }
            backgroundModeLock.unlock()
            if start {
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    guard let self else { return }
                    let computed = self.loadBackgroundMode()
                    self.backgroundModeLock.lock()
                    self.backgroundLoading = false
                    self.backgroundRetryAfter = computed == nil ? ProcessInfo.processInfo.systemUptime + 1 : 0
                    self.backgroundModeLock.unlock()
                    if computed != nil {
                        DispatchQueue.main.async { [weak self] in
                            guard self != nil else { return }
                            refreshDecodedWallpaper()
                        }
                    }
                }
            }
            return visible ?? fallbackBackgroundMode(colors)
        }
        if let loaded = loadBackgroundMode() { return loaded }
        backgroundModeLock.lock()
        let visible = _backgroundMode ?? provisionalBackground
        backgroundModeLock.unlock()
        return visible ?? fallbackBackgroundMode(colors)
    }

    private func loadBackgroundMode() -> TableBackgroundMode? {
        guard let computed = decodedBackgroundMode(wallpaper.wallpaper, palette: colors, maxSize: backgroundSize, emoticonThemes: self.emoticonThemes, scaleFactor: scaleFactor) else {
            return nil
        }
        if case .emoticon = wallpaper.wallpaper {
        } else {
            cacheBackground(wallpaper.wallpaper, palette: colors, size: backgroundSize, background: computed, scaleFactor: scaleFactor)
        }
        backgroundModeLock.lock()
        self._backgroundMode = computed
        self.provisionalBackground = nil
        backgroundModeLock.unlock()
        return computed
    }
    public init(colors: ColorPalette, cloudTheme: TelegramTheme?, search: SearchTheme, chatList: TelegramChatListTheme, tabBar: TelegramTabBarTheme, icons: TelegramIconsTheme, bubbled: Bool, fontSize: CGFloat, wallpaper: ThemeWallpaper, generated: Bool = false, emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] = [], backgroundSize: NSSize = NSMakeSize(1040, 1580), liquidGlass: Bool = System.liquidGlassAvailable, liteMode: LiteMode = TelegramPresentationTheme.currentLiteMode(), scaleFactor: CGFloat = System.backingScale, contentFilter: ContentFilter = .none, fonts: LoomFontFamily = .system) {
        self.chatList = chatList
        #if !SHARE
            self.chat = TelegramChatColors(colors, bubbled)
        #endif
        self.backgroundSize = backgroundSize
        self.tabBar = tabBar
        self.icons = icons.atScale(scaleFactor)
        self.wallpaper = wallpaper
        self.bubbled = bubbled
        self.emoticonThemes = emoticonThemes
        self.fontSize = fontSize
        self.cloudTheme = cloudTheme
        self.liquidGlass = liquidGlass && System.liquidGlassAvailable
        self.liteMode = liteMode
        self.scaleFactor = scaleFactor
        let inputSelectingColor = colors.parent.isMonochrome ? colors.selectText
            : colors.isDark ? colors.accentSelect : colors.accentSelect.withAlphaComponent(0.65)
        super.init(colors: colors, search: search, inputTheme: .init(quote: .init(foreground: .init(main: colors.accent), icon: TelegramThemeHooks.shared.image(.iconQuote), collapse: TelegramThemeHooks.shared.image(.iconQuoteCollapse), expand: TelegramThemeHooks.shared.image(.iconQuoteExpand)), indicatorColor: colors.accent, backgroundColor: colors.background, selectingColor: inputSelectingColor, textColor: colors.text, accentColor: colors.accent, grayTextColor: colors.grayText, fontSize: fontSize), contentFilter: contentFilter, fonts: fonts)
        if !Thread.isMainThread && generated {
            _ = self.backgroundMode
        }
    }
    
    public static func currentLiteMode() -> LiteMode { TelegramThemeHooks.shared.liteMode() }
    open var dark: Bool { colors.isDark }
    #if !SHARE
    open var insantPageThemeType: InstantPageThemeType { colors.isDark ? .dark : .light }
    #endif
    open override func isEqual(_ other: PresentationTheme) -> Bool {
        if self === other { return true }
        guard let other = other as? TelegramPresentationTheme else { return false }
        guard colors == other.colors, bubbled == other.bubbled, fontSize == other.fontSize, contentFilter == other.contentFilter,
              fonts == other.fonts, wallpaper == other.wallpaper, backgroundRevision == other.backgroundRevision, backgroundSize == other.backgroundSize,
              liquidGlass == other.liquidGlass, liteMode == other.liteMode, scaleFactor == other.scaleFactor, cloudTheme == other.cloudTheme,
              emoticonThemes.count == other.emoticonThemes.count else { return false }
        for (l, r) in zip(emoticonThemes, other.emoticonThemes) where l.0 != r.0 { return false }
        if case .emoticon = wallpaper.wallpaper {
            let lhs = wallpaperSource, rhs = other.wallpaperSource
            return lhs === rhs || (lhs.wallpaper.wallpaper == rhs.wallpaper.wallpaper && lhs.backgroundRevision == rhs.backgroundRevision
                && lhs.backgroundSize == rhs.backgroundSize && lhs.scaleFactor == rhs.scaleFactor && lhs.colors == rhs.colors)
        }
        return true
    }
    private var wallpaperSource: TelegramPresentationTheme {
        var source = self
        while case let .emoticon(emoticon) = source.wallpaper.wallpaper {
            guard let selected = source.emoticonThemes.first(where: { $0.0.id == emoticon.strippedEmoji }) else { break }
            source = selected.1
        }
        return source
    }
    open func withUpdatedColors(_ colors: ColorPalette) -> TelegramPresentationTheme { copy(colors: colors) }
    func withUpdatedColors(_ colors: ColorPalette, wallpaper: ThemeWallpaper) -> TelegramPresentationTheme {
        type(of: self) == TelegramPresentationTheme.self ? copy(colors: colors, wallpaper: wallpaper) : withUpdatedColors(colors).withUpdatedWallpaper(wallpaper)
    }
    open func withUpdatedEmoticonThemes(_ emoticonThemes: [(ChatTheme, TelegramPresentationTheme)]) -> TelegramPresentationTheme { copy(emoticonThemes: emoticonThemes) }
    open func withUpdatedFontSize(_ fontSize: CGFloat) -> TelegramPresentationTheme { copy(fontSize: fontSize) }
    open func withUpdatedChatMode(_ bubbled: Bool) -> TelegramPresentationTheme { copy(bubbled: bubbled) }
    open func new() -> TelegramPresentationTheme { copy(refreshPlatform: true) }
    open func withUpdatedBackgroundSize(_ size: NSSize) -> TelegramPresentationTheme { copy(backgroundSize: size) }
    open func withUpdatedWallpaper(_ wallpaper: ThemeWallpaper) -> TelegramPresentationTheme { copy(wallpaper: wallpaper) }
    public func withIcons(_ icons: TelegramIconsTheme) -> TelegramPresentationTheme { copy(icons: icons) }

    private func copy(
        colors: ColorPalette? = nil, bubbled: Bool? = nil, fontSize: CGFloat? = nil,
        wallpaper: ThemeWallpaper? = nil, emoticonThemes: [(ChatTheme, TelegramPresentationTheme)]? = nil,
        backgroundSize: NSSize? = nil, refreshPlatform: Bool = false, icons replaced: TelegramIconsTheme? = nil
    ) -> TelegramPresentationTheme {
        let palette = colors ?? self.colors
        let chatMode = bubbled ?? self.bubbled
        let icons = replaced ?? (colors != nil || bubbled != nil ? TelegramThemeHooks.shared.icons(palette, chatMode) : self.icons)
        let result = TelegramPresentationTheme(
            colors: palette, cloudTheme: cloudTheme, search: search, chatList: chatList, tabBar: tabBar,
            icons: icons, bubbled: chatMode, fontSize: fontSize ?? self.fontSize,
            wallpaper: wallpaper ?? self.wallpaper, emoticonThemes: emoticonThemes ?? self.emoticonThemes,
            backgroundSize: backgroundSize ?? self.backgroundSize,
            liquidGlass: refreshPlatform ? System.liquidGlass : liquidGlass,
            liteMode: refreshPlatform ? TelegramPresentationTheme.currentLiteMode() : liteMode,
            scaleFactor: refreshPlatform ? System.backingScale : scaleFactor, contentFilter: contentFilter, fonts: fonts
        )
        result.backgroundRevision = backgroundRevision
        result.inheritBackground(from: self)
        return result
    }
}

let _themeSignal:ValuePromise<TelegramPresentationTheme> = ValuePromise(ignoreRepeated: true)

private final class ThemeObservers {
    private let lock = NSLock()
    private let observers = Bag<Subscriber<TelegramPresentationTheme, NoError>>()
    private var subscription: Disposable?
    private var current: TelegramPresentationTheme?
    private var revision = 0
    private var deliveredOnMain = 0

    init() {
        subscription = _themeSignal.get().start(next: { [weak self] value in
            self?.publish(value)
        })
    }

    deinit {
        subscription?.dispose()
    }

    private func publish(_ value: TelegramPresentationTheme) {
        lock.lock()
        let previous = current
        current = value
        revision += 1
        let revision = self.revision
        let targets = observers.copyItems()
        lock.unlock()
        withExtendedLifetime(previous) {}

        guard !targets.isEmpty else { return }
        if Thread.isMainThread {
            deliver(value, revision: revision, to: targets)
        } else {
            DispatchQueue.main.async { [self] in
                deliver(value, revision: revision, to: targets)
            }
        }
    }

    private func deliver(_ value: TelegramPresentationTheme, revision: Int, to targets: [Subscriber<TelegramPresentationTheme, NoError>]) {
        guard revision > deliveredOnMain else { return }
        deliveredOnMain = revision
        for target in targets {
            guard deliveredOnMain == revision else { return }
            target.putNext(value)
        }
    }

    func subscribe(_ subscriber: Subscriber<TelegramPresentationTheme, NoError>) -> Disposable {
        lock.lock()
        let value = current
        let revision = self.revision
        let index = observers.add(subscriber)
        lock.unlock()

        if let value {
            Queue.mainQueue().async { [self] in
                if revision >= deliveredOnMain {
                    subscriber.putNext(value)
                }
            }
        }
        return ActionDisposable { [self] in
            lock.lock()
            observers.remove(index)
            lock.unlock()
        }
    }
}

public let themeSignal = Signal(ThemeObservers().subscribe)

extension ColorPalette {
    public var transparentBackground: NSColor {
        return NSColor(patternImage: NSImage(cgImage: theme.icons[.transparentBackground], size: theme.icons[.transparentBackground].backingSize))
    }
}
