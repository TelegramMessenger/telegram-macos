import Cocoa
import FoundationUtils
import ColorPalette
import FilePanels
import ImageDecodeXPC
import InAppSettings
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
import TGUIKit
import ThemeSettings

final class WallpaperPickerLoomLibrary {
    struct Item: Equatable {
        let id: String
        let wallpaper: Wallpaper
        let cloudWallpaper: TelegramWallpaper?
        let selected: Bool
        let isDark: Bool

        var kind: String {
            switch wallpaper {
            case .none: return "default"
            case .builtin: return "builtin"
            default: return "wallpaper"
            }
        }

        var canPreview: Bool {
            switch wallpaper {
            case .image, .file, .color, .gradient: return true
            default: return false
            }
        }

        var canDelete: Bool {
            cloudWallpaper != nil && !selected && kind == "wallpaper"
        }

        var accessibilityKind: String {
            switch wallpaper {
            case .none, .builtin:
                return L.chatWallpaper.empty
            case let .color(color):
                return localizedString(NSColor(rgb: color & 0xffffff).accessibilityHueKey)
            case .gradient:
                return L.voiceOver.wallpaperGradient
            case let .file(_, _, _, isPattern, _):
                return isPattern ? L.voiceOver.wallpaperPattern : L.voiceOver.wallpaperPhoto
            case .image, .custom:
                return L.voiceOver.wallpaperPhoto
            case let .emoticon(emoticon):
                return emoticon
            }
        }

        var colors: [String] {
            switch wallpaper {
            case let .color(color):
                return [Self.hex(color)]
            case let .gradient(_, colors, _):
                return colors.map(Self.hex)
            case .builtin:
                return ["#dbddbb", "#6ba587", "#d5d88d", "#88b884"]
            default:
                return []
            }
        }

        var rotation: Int {
            if case let .gradient(_, _, rotation) = wallpaper {
                return Int(rotation ?? 0)
            }
            return 0
        }

        var thumb: String {
            switch wallpaper {
            case .builtin:
                return "\(WallpaperPickerImages.prefix)builtin"
            case let .image(representations, _):
                guard let largest = largestImageRepresentation(representations) else { return "" }
                return "\(WallpaperPickerImages.prefix)image-\(largest.resource.id.stringRepresentation)"
            case let .file(_, file, settings, isPattern, _):
                let colors = settings.colors.map(String.init).joined(separator: ",")
                let tone = isPattern ? "-\(isDark ? "d" : "l")" : ""
                return "\(WallpaperPickerImages.prefix)file-\(file.fileId.id)-\(isPattern ? 1 : 0)-\(settings.intensity ?? -1)-\(settings.rotation ?? 0)-\(colors)\(tone)"
            default:
                return ""
            }
        }

        private static func hex(_ color: UInt32) -> String {
            String(format: "#%06x", color & 0xffffff)
        }

        var value: Value {
            .record([
                "id": .string(id), "kind": .string(kind), "label": .string(accessibilityKind),
                "preview": .bool(canPreview), "cloud": .bool(cloudWallpaper != nil), "selected": .bool(selected),
                "colors": .list(colors.map { .string($0) }), "rotation": .int(rotation), "thumb": .string(thumb),
            ])
        }
    }

    private let context: any AccountContextProtocol
    private let selected: Wallpaper
    private let source: WallpaperSource
    private let onComplete: ((TelegramWallpaper?) -> Void)?
    private let removed = ValuePromise<[Wallpaper]>([], ignoreRepeated: true)
    private var removedWallpapers: [Wallpaper] = []
    private var items: [String: Item] = [:]
    let images: WallpaperPickerImages
    private let importWork = MetaDisposable()
    private var importRevision = 0
    private var filePanelOpen = false

    init(context: any AccountContextProtocol, selected: Wallpaper, source: WallpaperSource, onComplete: ((TelegramWallpaper?) -> Void)?) {
        self.context = context
        self.selected = selected
        self.source = source
        self.onComplete = onComplete
        self.images = WallpaperPickerImages(account: context.account)
        images.fallback = (context as? LoomUIContextProviding)?.loomImages
    }

    deinit {
        importWork.dispose()
    }

    var analytics: Value {
        if case .chat = source {
            return .string("chat.wallpaper")
        }
        return .string("settings.appearance.wallpaper")
    }

    var libraries: LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("wallpaperPicker.items") { [self] _, _, update in
            observeItems(update)
        }
        libraries.implementAction("wallpaperPicker.importFile") { [self] args, call in
            let event = args[0].text
            importFile { call.send(event, [$0]) }
        }
        libraries.implementAction("wallpaperPicker.cancelImport") { [self] _, _ in
            cancelImport()
        }
        libraries.implementAction("wallpaperPicker.preview") { [self] args, _ in
            guard let item = items[args[0].text], item.canPreview else { return }
            let previewSource = item.cloudWallpaper.map { source.withWallpaper($0) } ?? source
            showPreview(item.wallpaper, source: previewSource)
        }
        libraries.implementAction("wallpaperPicker.apply") { [self] args, _ in
            guard let item = items[args[0].text], !item.canPreview else { return }
            if case let .chat(peer, _) = source {
                _ = context.engine.themes.setChatWallpaper(peerId: peer.id, wallpaper: nil, forBoth: false).start()
            } else {
                let accountManager = context.sharedContext.accountManager
                _ = updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                    settings.updateWallpaper { $0.withUpdatedWallpaper(item.wallpaper) }.saveDefaultWallpaper()
                }).start()
            }
        }
        libraries.implementAction("wallpaperPicker.delete") { [self] args, _ in
            guard let item = items[args[0].text], item.canDelete, let cloudWallpaper = item.cloudWallpaper else { return }
            _ = deleteWallpaper(account: context.account, wallpaper: cloudWallpaper).start()
            removedWallpapers.append(item.wallpaper)
            removed.set(removedWallpapers)
        }
        return libraries
    }

    private var wallpaperPhase: Int {
        let loomTheme = (context as? LoomUIContextProviding)?.loomUI.context.theme
        return loomTheme?.wallpaperProvider?().phase ?? loomTheme?.wallpaperPhase ?? 0
    }

    private func observeItems(_ update: @escaping (Value) -> Void) -> () -> Void {
        let selected = self.selected
        let signal = combineLatest(queue: prepareQueue, context.engine.themes.wallpapers(), removed.get(), appearanceSignal)
            |> map { wallpapers, removed, appearance in
                (Self.makeItems(wallpapers: wallpapers, selected: selected, removed: removed, presentation: appearance.presentation), appearance.presentation.colors)
            }
            |> deliverOnMainQueue
        let disposable = signal.start(next: { [weak self] items, palette in
            guard let self else { return }
            let indexed = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            self.images.register(items, palette: palette)
            self.items = indexed
            update(.record(["ready": .bool(true), "items": .list(items.map(\.value)), "phase": .int(self.wallpaperPhase)]))
        })
        return { disposable.dispose() }
    }

    static func makeItems(wallpapers: [TelegramWallpaper], selected: Wallpaper, removed: [Wallpaper], presentation: TelegramPresentationTheme) -> [Item] {
        let isDark = presentation.colors.isDark
        let accent = presentation.colors.basicAccent
        let fallback = Wallpaper.color(presentation.colors.accent != accent ? accent.argb : accent.lighter(amount: 0.25).argb)
        let primary: Wallpaper
        if case .gradient = selected {
            primary = selected
        } else {
            primary = fallback
        }
        var items = [
            Item(id: "default", wallpaper: .none, cloudWallpaper: nil, selected: selected.isSemanticallyEqual(to: .none), isDark: isDark),
            Item(id: "accent", wallpaper: primary, cloudWallpaper: nil, selected: selected.isSemanticallyEqual(to: primary), isDark: isDark),
        ]
        switch selected {
        case .none, .color, .gradient:
            break
        default:
            let cloud = wallpapers.first { Wallpaper($0).isSemanticallyEqual(to: selected) }
            items.append(Item(id: "selection", wallpaper: selected, cloudWallpaper: cloud, selected: true, isDark: isDark))
        }
        var seen: [String: Int] = [:]
        for cloud in wallpapers {
            let wallpaper = Wallpaper(cloud)
            let baseId: String
            switch cloud {
            case let .file(file):
                guard !file.isPattern || !file.settings.colors.isEmpty else { continue }
                baseId = "file-\(file.id)"
            case let .builtin(settings):
                baseId = "builtin-\(settings.colors.map(String.init).joined(separator: "-"))"
            case let .color(color):
                baseId = "color-\(color)"
            case let .gradient(gradient):
                baseId = "gradient-\(gradient.id ?? 0)-\(gradient.colors.map(String.init).joined(separator: "-"))"
            case let .image(images, _):
                baseId = "image-\(images.last?.resource.id.stringRepresentation ?? "")"
            case let .emoticon(emoticon):
                baseId = "emoji-\(emoticon)"
            }
            guard !selected.isSemanticallyEqual(to: wallpaper), !removed.contains(where: { $0.isSemanticallyEqual(to: wallpaper) }) else { continue }
            let occurrence = seen[baseId, default: 0]
            seen[baseId] = occurrence + 1
            items.append(Item(id: "cloud-\(baseId)-\(occurrence)", wallpaper: wallpaper, cloudWallpaper: cloud, selected: false, isDark: isDark))
        }
        return items
    }

    private func showPreview(_ wallpaper: Wallpaper, source: WallpaperSource) {
        if let modal = WallpaperPreviewController(context, wallpaper: wallpaper, source: source, onComplete: onComplete) {
            showModal(with: modal, for: context.window)
        }
    }

    private func cancelImport() {
        importRevision += 1
        importWork.set(nil)
    }

    private func importFile(_ update: @escaping (Value) -> Void) {
        guard !filePanelOpen else { return }
        filePanelOpen = true
        let revision = importRevision
        filePanel(with: photoExts, allowMultiple: false, for: context.window, completion: { [weak self] paths in
            guard let self else { return }
            self.filePanelOpen = false
            guard self.importRevision == revision, let path = paths?.first else { return }
            let read = Signal<Data?, NoError> { subscriber in
                let data = fs(path).flatMap { size in
                    size < 10 * 1024 * 1024 ? isolatedImageData(contentsOf: URL(fileURLWithPath: path)) : nil
                }
                subscriber.putNext(data)
                subscriber.putCompletion()
                return EmptyDisposable
            } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
            let postbox = self.context.account.postbox
            let load = read |> mapToSignal { data -> Signal<[TelegramMediaImageRepresentation]?, NoError> in
                data.map { importWallpaperImage(postbox: postbox, data: $0) } ?? .single(nil)
            } |> deliverOnMainQueue
            self.importWork.set(load.start(next: { [weak self] images in
                guard let self, self.importRevision == revision else { return }
                if let images {
                    self.showPreview(.image(images, settings: WallpaperSettings()), source: self.source)
                } else {
                    update(.string("invalid"))
                }
            }))
        })
    }
}

final class WallpaperPickerImages: LoomImageSource {
    static let prefix = "wallpaperPicker:"

    private let account: Account
    private let pipeline = LoomImagePipeline()
    private var wallpapers: [String: Wallpaper] = [:]
    private var palette: ColorPalette = theme.colors
    var fallback: LoomImageSource?

    init(account: Account) {
        self.account = account
        pipeline.register(Self.prefix) { [weak self] name, size, scale, deliver in
            self?.load(name, size: size, scale: scale, deliver: deliver)
        }
    }

    func register(_ items: [WallpaperPickerLoomLibrary.Item], palette: ColorPalette) {
        self.palette = palette
        var next: [String: Wallpaper] = [:]
        for item in items where !item.thumb.isEmpty {
            next[item.thumb] = item.wallpaper
        }
        wallpapers = next
    }

    private func owns(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix)
    }

    func handles(_ name: String) -> Bool {
        owns(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        owns(name) ? pipeline.appliesTransforms(name) : fallback?.appliesTransforms(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        owns(name) ? pipeline.loadImage(name, size: size, scale: scale, update: update) : fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        owns(name) ? pipeline.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        owns(name) ? false : fallback?.drawsRowThumbInWindowSpace(name) ?? false
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        owns(name) ? nil : fallback?.imageSize(name, scale: scale)
    }

    func contentIdentity(_ name: String) -> String {
        owns(name) ? name : fallback?.contentIdentity(name) ?? name
    }

    private func load(_ name: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        guard let wallpaper = wallpapers[name], size.width > 0, size.height > 0 else { return nil }
        let arguments: TransformImageArguments
        let signal: Signal<ImageDataTransformation, NoError>
        switch wallpaper {
        case .builtin:
            arguments = TransformImageArguments(corners: ImageCorners(), imageSize: CGSize(), boundingSize: size, intrinsicInsets: NSEdgeInsets())
            signal = settingsBuiltinWallpaperImage(account: account, scale: scale)
        case let .image(representations, _):
            guard let largest = largestImageRepresentation(representations) else { return nil }
            arguments = TransformImageArguments(corners: ImageCorners(), imageSize: largest.dimensions.size.aspectFilled(size), boundingSize: size, intrinsicInsets: NSEdgeInsets())
            signal = chatWallpaper(account: account, representations: representations, mode: .thumbnail, isPattern: false, autoFetchFullSize: true, scale: scale, palette: palette)
        case let .file(slug, file, settings, isPattern, _):
            let dimensions = file.dimensions ?? PixelDimensions(width: 600, height: 600)
            let representation = TelegramMediaImageRepresentation(dimensions: dimensions, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            var emptyColor: TransformImageEmptyColor?
            if isPattern {
                let intensity = settings.intensity.map { CGFloat($0) / 100.0 } ?? 0.5
                if settings.colors.count == 1, let color = settings.colors.first {
                    emptyColor = .color(NSColor(rgb: color, alpha: intensity))
                } else {
                    emptyColor = .gradient(colors: settings.colors.map { NSColor(rgb: $0) }, intensity: intensity, rotation: settings.rotation)
                }
            }
            arguments = TransformImageArguments(corners: ImageCorners(), imageSize: dimensions.size.aspectFilled(isPattern ? NSMakeSize(300, 300) : size), boundingSize: size, intrinsicInsets: NSEdgeInsets(), emptyColor: emptyColor)
            signal = chatWallpaper(account: account, representations: [representation], file: file, slug: slug, mode: .thumbnail, isPattern: isPattern, autoFetchFullSize: true, scale: scale, palette: palette)
        default:
            return nil
        }
        let rendered: Signal<(CGImage, Bool)?, NoError> = signal |> mapToSignal { transformation -> Signal<(CGImage, Bool)?, NoError> in
            let prepared = Signal<ImageDataTransformation, NoError> { subscriber in
                let ready = {
                    subscriber.putNext(transformation)
                    subscriber.putCompletion()
                }
                if let prepare = transformation.prepare {
                    prepare(arguments, transformation.data, ready)
                } else {
                    ready()
                }
                return EmptyDisposable
            }
            return prepared |> deliverOn(graphicsThreadPool) |> map { result -> (CGImage, Bool)? in
                guard let context = result.execute(arguments, result.data), let image = context.generateImage() else { return nil }
                return (image, result.data.fullSizeComplete)
            }
        }
        let bounded = rendered |> take(until: { (result: (CGImage, Bool)?) -> SignalTakeAction in
            SignalTakeAction(passthrough: true, complete: result?.1 == true)
        })
        let disposable = bounded.start(next: { result in
            guard let result else { return }
            deliver(result.0, result.1)
        })
        return { disposable.dispose() }
    }
}
