import Cocoa
import ColorPalette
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
    var cg = colors.documentColors.mapValues(\.cgColor)
    LoomSkinThemeKeys.cascade(&cg)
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
        "theme:Icon_SearchSaved:white": { theme.icons[.searchSaved] },
        "theme:Icon_AuthorHidden:white": { theme.icons[.chat_hidden_author] },
        "icon.searchField": {
            if searchFieldIcon == nil {
                searchFieldIcon = themeImage(.iconSearchField).precomposed(colors.grayIcon)
            }
            return searchFieldIcon
        },
        "icon.searchClear": {
            if searchClearIcon == nil {
                searchClearIcon = themeImage(.iconSearchClear).precomposed(colors.grayIcon)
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
    loomTheme.imageScale = Platform.current.screens.main?.backingScaleFactor ?? 1
    loomTheme.hostTextContentFilter = theme.hostTextContentFilter
    return loomTheme
}

func shareExtensionLoomContext(_ presentation: TelegramPresentationTheme, libraries: LoomLibraries = LoomLibraries()) -> LoomUIContext {
    var context = LoomUIContext(theme: shareExtensionLoomTheme(presentation), localize: _NSLocalizedString)
    context.libraries = libraries
    context.format = { key, args in
        let text = translate(key: key, args.map { $0.shareExtensionLocalizedArgument })
        return text == "UndefinedKey" ? nil : text
    }
    return context
}

extension LoomView {
    static var shareSmoothText: Bool { (Platform.current.screens.main?.backingScaleFactor ?? 1) == 1 }

    func trackShareSmoothText() {
        onWindowChange = { [weak self] change in
            let window: NSWindow? = switch change {
            case let .attachment(attached): attached
            case let .backingProperties(changed): changed
            }
            self?.publish("smoothText", .bool((window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 1) == 1))
        }
    }
}

enum ShareExtensionDocumentLoader {
    static let empty = Document(state: [], exprs: [], nodes: [])
    private static let lock = NSLock()
    private static var cachedDocument: Document?

    static func bundled(_ name: String, in bundle: Bundle, required: Bool = true) -> Document? {
        guard let url = bundle.url(forResource: name, withExtension: "loomb") else {
            if required { NSLog("ShareLoom: missing %@.loomb", name) }
            return nil
        }
        do {
            return try Document(data: Data(contentsOf: url), limits: .bundled)
        } catch {
            NSLog("ShareLoom: failed to load %@.loomb: %@", name, String(describing: error))
            return nil
        }
    }

    static func cached() -> Document? {
        lock.lock()
        defer { lock.unlock() }
        return cachedDocument
    }

    static func load(bundle: Bundle, libraries: LoomLibraries) -> Document? {
        if let existing = cached() {
            return existing
        }
        var loaded = bundled("share.extension", in: bundle, required: false)
        if loaded == nil, let sourceURL = bundle.url(forResource: "share.extension", withExtension: "loom"),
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
