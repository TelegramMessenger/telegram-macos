import Cocoa
import LoomAppKit; import Colors
import TelegramIconsTheme
import TelegramThemeShare
import Localization
import LoomCore
import LoomUI
import LoomTelegram

private extension Value {
    var shareExtensionLocalizedArgument: CVarArg {
        switch self {
        case let .int(value): return value
        case let .double(value): return value
        case let .bool(value): return value ? 1 : 0
        default: return text
        }
    }
}

func shareExtensionLoomTheme(_ presentation: TelegramPresentationTheme) -> LoomTheme {
    let theme = presentation
    let colors = theme.colors
    let map: [String: NSColor] = [
        "text": colors.text,
        "secondary": colors.grayText,
        "listGray": colors.listGrayText,
        "muted": colors.listGrayText,
        "accent": colors.accent,
        "accentText": colors.underSelectedColor,
        "background": colors.listBackground,
        "groupedBackground": colors.listBackground,
        "card": colors.background,
        "surface": colors.grayBackground,
        "separator": colors.border,
        "track": colors.grayForeground,
        "progressTrack": colors.grayUI,
        "disabledTrack": colors.grayTransparent,
        "highlight": colors.grayHighlight,
        "red": colors.redUI,
        "green": colors.greenUI,
        "link": colors.link,
        "selection": colors.selectText,
        "focus": colors.focusAnimationColor,
        "grayIcon": colors.grayIcon,
        "accentIcon": colors.accentIcon,
        "indicator": colors.indicatorColor,
        "accentSelect": colors.accentSelect,
        "listSelection": colors.listSelectionBackground,
        "listSelectionText": colors.listSelectionText,
        "listSelectionGray": colors.listSelectionGrayText,
        "accentHighlight": colors.accent.highlighted,
        "white": .white,
        "black": .black,
        "clear": .clear,
        "gray": colors.grayText,
        "blue": colors.accent,
        "orange": NSColor(0xff9500),
        "purple": NSColor(0xaf52de),
        "pink": NSColor(0xff2d55),
        "indigo": NSColor(0x5856d6),
        "teal": NSColor(0x30b0c7),
        "yellow": NSColor(0xffcc00),
    ]
    var cg: [String: CGColor] = [:]
    for (name, color) in map {
        cg[name] = color.cgColor
    }
    LoomSkinThemeKeys.complete(&cg, dark: colors.isDark, srgb: { LoomTheme.rgb($0) }, faded: { $0.copy(alpha: $0.alpha * CGFloat($1)) ?? $0 })
    let fonts: [String: (CGFloat, String)] = [
        "largeTitle": (18, "semibold"),
        "title": (15, "medium"),
        "title2": (14, "medium"),
        "headline": (13, "medium"),
        "body": (13, "regular"),
        "row": (14, "regular"),
        "callout": (12, "regular"),
        "subheadline": (12, "regular"),
        "caption": (11.5, "regular"),
        "footnote": (11, "regular"),
    ]
    var searchFieldIcon: CGImage?
    var searchClearIcon: CGImage?
    var menuSelectedIcon: CGImage?
    let named: [String: () -> CGImage?] = [
        "icon.modalClose": { theme.icons[.modalClose] },
        "icon.passcodeLogin": { theme.icons[.passcodeLogin] },
        "icon.chatNavigationBack": { theme.icons[.chatNavigationBack] },
        "icon.chatSendMessage": { theme.icons[.chatSendMessage] },
        "icon.chatToggleSelected": { theme.icons[.chatToggleSelected] },
        "icon.chatToggleUnselected": { theme.icons[.chatToggleUnselected] },
        "icon.emptySearch": { theme.icons[.emptySearch] },
        "icon.searchField": {
            if searchFieldIcon == nil {
                searchFieldIcon = TelegramThemeHooks.shared.image(.iconSearchField).precomposed(colors.grayIcon)
            }
            return searchFieldIcon
        },
        "icon.searchClear": {
            if searchClearIcon == nil {
                searchClearIcon = TelegramThemeHooks.shared.image(.iconSearchClear).precomposed(colors.grayIcon)
            }
            return searchClearIcon
        },
        "icon.menuSelected": {
            if menuSelectedIcon == nil {
                menuSelectedIcon = LoomImageNames.named("Icon_Menu_Selected")?.precomposed(colors.text)
            }
            return menuSelectedIcon
        },
    ]
    var loomTheme = LoomTheme(colors: cg, fontSizes: fonts, isDark: colors.isDark, images: { name in
        named[name]?()
    })
    loomTheme.imageScale = System.backingScale
    let filter = theme.contentFilter
    if !filter.isIdentity {
        loomTheme.hostTextContentFilter = .init(id: filter, applyBGRA: filter.applyBGRA)
    }
    return loomTheme
}

func shareExtensionLoomContext(_ presentation: TelegramPresentationTheme, libraries: LoomLibraries) -> LoomUIContext {
    var context = LoomUIContext(theme: shareExtensionLoomTheme(presentation), localize: _NSLocalizedString)
    context.libraries = libraries
    context.format = { key, args in
        let text = translate(key: key, args.map { $0.shareExtensionLocalizedArgument })
        return text == "UndefinedKey" ? nil : text
    }
    return context
}

enum ShareExtensionDocumentLoader {
    private static let lock = NSLock()
    private static var cachedDocument: Document?

    static func cached() -> Document? {
        lock.lock()
        defer { lock.unlock() }
        return cachedDocument
    }

    static func load(bundle: Bundle, libraries: LoomLibraries) -> Document? {
        if let existing = cached() {
            return existing
        }
        var loaded: Document?
        if let binaryURL = bundle.url(forResource: "share.extension", withExtension: "loomb"),
           let data = try? Data(contentsOf: binaryURL),
           let document = try? Document(data: data, limits: .bundled) {
            loaded = document
        } else if let sourceURL = bundle.url(forResource: "share.extension", withExtension: "loom"),
                  let source = try? String(contentsOf: sourceURL, encoding: .utf8) {
            do {
                loaded = try LoomCompilation.document(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            } catch {
                NSLog("ShareLoom: failed to compile share.extension.loom")
            }
        }
        if let loaded {
            lock.lock()
            cachedDocument = loaded
            lock.unlock()
        }
        return loaded
    }
}
