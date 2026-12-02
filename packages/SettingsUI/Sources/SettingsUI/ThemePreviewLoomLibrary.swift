import Cocoa
import ColorPalette
import FoundationUtils
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import ThemeSettings
import TGUIKit

public enum ThemePreviewSource {
    case cloudTheme(TelegramTheme)
}

public enum ThemePreviewLoomLibrary {
    static func make(context: any AccountContextProtocol, source: ThemePreviewSource) -> LoomScreenConfiguration {
        let libraries = LoomLibraries([LoomTelegramLibraries.themePreview])
        let model = ThemePreviewModel(context: context, source: source)
        libraries.implementSource("themePreview.load") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view), screen.images !== model {
                model.fallback = screen.images
                screen.images = model
            }
            return model.load(update)
        }
        libraries.implementAction("themePreview.apply") { arguments, _ in
            model.apply(bubbled: arguments.first?.isTruthy == true)
        }
        libraries.implementAction("themePreview.share") { [weak context] arguments, _ in
            guard let context, let slug = arguments.first?.asString, !slug.isEmpty else { return }
            AppActions.perform(.settingsShareLink, context, context.meUrlPrefix + "addtheme/\(slug)")
        }
        return LoomScreenConfiguration(libraries: libraries, media: model.makeMedia())
    }

    public static func checkboxImage(selected: Bool) -> CGImage? {
        generateImage(NSMakeSize(16, 16), rotatedContext: { size, context in
            context.clear(size.bounds)
            context.setStrokeColor(NSColor.white.cgColor)
            context.setLineWidth(2)
            context.strokeEllipse(in: size.bounds.insetBy(dx: 1, dy: 1))
            if selected {
                context.setFillColor(NSColor.white.cgColor)
                context.fillEllipse(in: size.bounds)
                context.setBlendMode(.clear)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.move(to: CGPoint(x: 4, y: 9))
                context.addLine(to: CGPoint(x: 7, y: 12))
                context.addLine(to: CGPoint(x: 12.025, y: 5.97))
                context.strokePath()
            }
        })
    }
}

private final class ThemePreviewModel: LoomImageSource {
    private let preparationQueue = Queue(name: "ThemePreview.Preparation")
    private let context: any AccountContextProtocol
    private let source: ThemePreviewSource
    private let imagePrefix = "theme-preview:\(UUID().uuidString):"
    private var preview: TelegramPresentationTheme
    private var canApply = false
    private var revision = 0
    private var patternImage: CGImage?

    var fallback: LoomImageSource?

    init(context: any AccountContextProtocol, source: ThemePreviewSource) {
        self.context = context
        self.source = source
        self.preview = theme.withUpdatedChatMode(true).withUpdatedBackgroundSize(NSMakeSize(350, 350))
    }

    private var cloudTheme: TelegramTheme {
        switch source {
        case let .cloudTheme(cloudTheme):
            return cloudTheme
        }
    }

    private func state(status: String) -> Value {
        .record([
            "status": .string(status),
            "bubbles": .string("\(imagePrefix)bubbles:\(revision)"),
            "list": .string("\(imagePrefix)list:\(revision)"),
            "wallpaper": wallpaper(),
            "slug": .string(cloudTheme.slug),
            "glass": .bool(System.liquidGlass),
        ])
    }

    private var patternPrefix: String { imagePrefix + "pattern:" }

    private static func hex(_ color: NSColor) -> Value {
        .string(String(format: "#%06x", color.rgb))
    }

    private func wallpaper() -> Value {
        var bubbles: [String: Value] = ["colors": .list([]), "rotation": .int(0), "pattern": .string(""), "intensity": .int(50)]
        patternImage = nil
        switch preview.withUpdatedChatMode(true).controllerBackgroundMode {
        case let .color(color):
            bubbles["colors"] = .list([Self.hex(color)])
        case let .gradient(colors, rotation):
            bubbles["colors"] = .list(colors.map(Self.hex))
            bubbles["rotation"] = .int(Int(rotation ?? 0))
        case let .background(image, intensity, colors, rotation, _):
            bubbles["colors"] = .list((colors ?? []).map(Self.hex))
            bubbles["rotation"] = .int(Int(rotation ?? 0))
            bubbles["intensity"] = .int(Int(intensity ?? 50))
            if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                patternImage = cgImage
                bubbles["pattern"] = .string("\(patternPrefix)\(revision)")
            }
        case .plain, .tiled:
            break
        }
        if case .list(let colors)? = bubbles["colors"], colors.isEmpty, patternImage == nil {
            bubbles["colors"] = .list([.string("card")])
        }
        let list: [String: Value] = ["colors": .list([Self.hex(preview.colors.chatBackground)]), "rotation": .int(0), "pattern": .string(""), "intensity": .int(50)]
        return .record(["bubbles": .record(bubbles), "list": .record(list)])
    }

    func load(_ update: @escaping (Value) -> Void) -> () -> Void {
        update(state(status: canApply ? "ready" : "loading"))
        guard !canApply else { return {} }

        let disposable = MetaDisposable()
        let start = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let load = self.loadCloudTheme(self.cloudTheme)
            let prepared = load
                |> deliverOn(self.preparationQueue)
                |> map { presentation in
                    _ = presentation?.backgroundMode
                    return presentation
                }
            disposable.set((prepared |> deliverOnMainQueue).start(next: { [weak self] presentation in
                guard let self else { return }
                if let presentation {
                    self.preview = presentation
                    self.canApply = true
                    self.revision += 1
                    update(self.state(status: "ready"))
                } else {
                    update(self.state(status: "failed"))
                }
            }))
        }
        DispatchQueue.main.async(execute: start)
        return {
            start.cancel()
            disposable.dispose()
        }
    }

    private func loadCloudTheme(_ cloudTheme: TelegramTheme) -> Signal<TelegramPresentationTheme?, NoError> {
        if let settings = cloudTheme.effectiveSettings {
            let cloud = settings.wallpaper
            let wallpaper = cloud.map { Wallpaper($0) } ?? (settings.baseTheme == .classic ? .builtin : .none)
            return moveWallpaperToCache(postbox: context.account.postbox, wallpaper: wallpaper)
                |> map { wallpaper in
                    theme.withUpdatedColors(settings.palette)
                        .withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper, associated: AssociatedWallpaper(cloud: cloud, wallpaper: wallpaper)))
                        .withUpdatedBackgroundSize(WallpaperDimensions.aspectFilled(NSMakeSize(600, 600)))
                }
        }
        guard let file = cloudTheme.file else { return .single(nil) }
        let palette = loadCloudPaletteAndWallpaper(context: context, file: file)
            |> map { data -> TelegramPresentationTheme? in
                guard let (palette, wallpaper, cloud) = data else { return nil }
                return theme.withUpdatedColors(palette)
                    .withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper, associated: AssociatedWallpaper(cloud: cloud, wallpaper: wallpaper)))
            }
        let mediaBox = context.account.postbox.mediaBox
        return Signal { subscriber in
            let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .other, reference: .media(media: AnyMediaReference.standalone(media: file), resource: file.resource)).start(error: { _ in
                subscriber.putNext(nil)
                subscriber.putCompletion()
            })
            let load = palette.start(next: subscriber.putNext, completed: subscriber.putCompletion)
            return ActionDisposable {
                load.dispose()
                fetch.dispose()
            }
        } |> take(1)
    }

    func apply(bubbled: Bool) {
        guard canApply else { return }
        let current = preview
        let colors = current.colors
        let cloud = cloudTheme
        _ = updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { settings in
            let updated = settings
                .withUpdatedPalette(colors)
                .updateWallpaper { _ in current.wallpaper }
                .withUpdatedCloudTheme(cloud)
                .withUpdatedBubbled(bubbled)
            let defaultTheme = DefaultTheme(local: colors.parent, cloud: DefaultCloudTheme(cloud: cloud, palette: colors, wallpaper: current.wallpaper.associated ?? AssociatedWallpaper(cloud: nil, wallpaper: current.wallpaper.wallpaper)))
            return (colors.isDark ? updated.withUpdatedDefaultDark(defaultTheme) : updated.withUpdatedDefaultDay(defaultTheme))
                .withUpdatedDefaultIsDark(colors.isDark)
                .saveDefaultAccent(color: PaletteAccentColor(colors.accent, colors.bubbleBackground_outgoing))
                .saveDefaultWallpaper()
                .withSavedAssociatedTheme()
        }).start()
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(patternPrefix) || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(patternPrefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        update(patternImage, false)
        return nil
    }

    func makeMedia() -> LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let self, element.style.image.hasPrefix(imagePrefix),
                  let preview = SettingsHooks.shared.makeThemeChatPreview(context),
                  let control = preview.makeControl() else { return nil }
            return ThemePreviewRowsControl(control: control) { [weak self] source in
                guard let self else { return }
                let bubbled = source.hasPrefix(imagePrefix + "bubbles:")
                let entries = AppearancePreviewRows.entries(context: context, bubbled: bubbled, sampleAuthor: true)
                preview.update(entries: entries, presentation: self.preview.withUpdatedChatMode(bubbled))
            }
        }
    }
}

private final class ThemePreviewRowsControl: LoomNativeControl {
    private let control: LoomNativeControl
    private let updatePreview: (String) -> Void
    private var source: String?

    var view: NSView { control.view }

    init(control: LoomNativeControl, updatePreview: @escaping (String) -> Void) {
        self.control = control
        self.updatePreview = updatePreview
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if source != element.style.image {
            source = element.style.image
            updatePreview(element.style.image)
        }
        control.update(element, theme: theme, animated: animated)
    }
}

public func loadCloudPaletteAndWallpaper(context: any AccountContextProtocol, file: TelegramMediaFile) -> Signal<(ColorPalette, Wallpaper, TelegramWallpaper?)?, NoError> {
    return context.account.postbox.mediaBox.resourceData(file.resource)
        |> filter { $0.complete }
        |> take(1)
        |> map { $0.read().flatMap { String(data: $0, encoding: .utf8) }.flatMap { importPalette(contents: $0) } }
        |> mapToSignal { palette -> Signal<(ColorPalette, Wallpaper, TelegramWallpaper?)?, NoError> in
            if let palette = palette {
                switch palette.wallpaper {
                case .builtin:
                    return .single((palette, Wallpaper.builtin, nil))
                case .none:
                    return .single((palette, Wallpaper.none, nil))
                case let .color(color):
                    return .single((palette, Wallpaper.color(color.argb), nil))
                case let .url(url):
                    let link = AppActions.perform(.settingsInAppLink, context, url as NSString) ?? .other
                    switch link {
                    case let .wallpaper(_, _, preview):
                        switch preview {
                        case let .slug(slug, settings):
                            return getWallpaper(network: context.account.network, slug: slug)
                                |> mapToSignal { cloud in
                                    return moveWallpaperToCache(postbox: context.account.postbox, wallpaper: Wallpaper(cloud).withUpdatedSettings(settings)) |> map { wallpaper in
                                        return (palette, wallpaper, cloud)
                                    } |> castError(GetWallpaperError.self)
                                }
                                |> `catch` { _ in
                                    return .single((palette, .none, nil))
                            }
                        default:
                            break
                        }
                    default:
                        break
                    }
                    return .single(nil)
                }
            } else {
                return .single(nil)
            }
    }
}
