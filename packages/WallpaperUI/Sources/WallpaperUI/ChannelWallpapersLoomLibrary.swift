import Cocoa
import DiceCache
import FilePanels
import ImageDecodeXPC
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

final class ChannelWallpapersLoomLibrary: LoomImageSource {
    struct Tile {
        let id: String
        let emoji: String
        let wallpaper: TelegramWallpaper?
        let presentation: TelegramPresentationTheme
        let sticker: StickerPackItem?
    }

    private let context: any AccountContextProtocol
    private let boostLevel: Int32
    private let requiredLevel: Int32
    private let badge: CGImage
    private let importWork = MetaDisposable()
    private var filePanelOpen = false
    private var importGeneration = 0
    private var themeGeneration = 0
    private var wallpapers: [String: TelegramWallpaper] = [:]
    private var images: [String: NSImage] = [:]
    private var importedWallpaper: TelegramWallpaper?
    private var importedImages: [String: NSImage] = [:]

    init(context: any AccountContextProtocol, boostLevel: Int32) {
        self.context = context
        self.boostLevel = boostLevel
        requiredLevel = (AppActions.perform(.wallpaperPremiumConfiguration, context) ?? WallpaperPlaceholderPremiumConfiguration()).minChannelCustomWallpaperLevel
        let legacyBadge = WallpaperHooks.shared.boostLevelBadgeImage(L.boost.badgeLevel(Int(requiredLevel)))
        badge = NSImage(cgImage: legacyBadge, size: legacyBadge.systemSize).precomposed(flipVertical: true)
    }

    deinit {
        importWork.dispose()
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, boostLevel: Int32, selected: (Bool, TelegramWallpaper?), onComplete: @escaping (TelegramWallpaper?) -> Void) -> (libraries: LoomLibraries, images: LoomImageSource, onResult: (Value) -> Void) {
        let session = ChannelWallpapersLoomLibrary(context: context, boostLevel: boostLevel)
        let libraries = LoomLibraries([LoomTelegramLibraries.channelWallpapers])
        libraries.implementSource("channelWallpapers.state") { _, call, update in
            session.observeWallpapers(peerId: peerId, selected: selected, call: call, update: update)
        }
        libraries.implementAction("channelWallpapers.importFile") { args, call in
            session.importFile(selected: args[0].text) { status, tile in
                call.send(args[1].text, [.string(status), tile])
            }
        }
        libraries.implementAction("channelWallpapers.cancelImport") { _, _ in
            session.importGeneration += 1
            session.importWork.set(nil)
        }
        return (libraries, session, { value in
            guard let id = value.asString else { return }
            onComplete(session.wallpaper(id))
        })
    }

    private func wallpaper(_ id: String) -> TelegramWallpaper? {
        id == "imported" ? importedWallpaper : wallpapers[id]
    }

    private func observeWallpapers(peerId: PeerId, selected: (Bool, TelegramWallpaper?), call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        update(record(loaded: false))
        let installed: Signal<TelegramWallpaper?, NoError>
        if selected.0 {
            installed = .single(selected.1)
        } else {
            installed = getCachedDataView(peerId: peerId, postbox: context.account.postbox)
                |> map { ($0 as? CachedChannelData)?.wallpaper }
                |> take(1)
        }
        let diceCache = context.diceCache
        let themes = accountChatThemes(for: context) |> mapToSignal { themes in
            diceCache.animatedEmojies(for: Set(themes.map { $0.0.id })) |> map { (themes, $0) }
        }
        let disposable = (combineLatest(themes, installed) |> deliverOnMainQueue).start(next: { [weak self] themesAndStickers, installed in
            guard let self else { return }
            let (themes, stickers) = themesAndStickers
            let tiles = themes.map { chatTheme, presentation in
                Tile(id: "theme-" + chatTheme.id, emoji: chatTheme.id, wallpaper: chatTheme.wallpaper, presentation: presentation, sticker: stickers[chatTheme.id])
            }
            var custom: Tile?
            var installedTheme = ""
            if let installed {
                switch installed {
                case .file, .image:
                    custom = Tile(id: "custom", emoji: "", wallpaper: installed, presentation: Self.customPresentation(installed), sticker: nil)
                case let .emoticon(emoji):
                    installedTheme = "theme-" + emoji
                default:
                    break
                }
            }
            let stickerFiles = (call.origin as? NSView).flatMap { LoomStickerFiles.owner(of: $0) }
            update(self.loadTiles(tiles, custom: custom, installedTheme: installedTheme, stickerFiles: stickerFiles))
        })
        return { disposable.dispose() }
    }

    static func customPresentation(_ wallpaper: TelegramWallpaper) -> TelegramPresentationTheme {
        let presentation = theme
        return WallpaperHooks.shared.generateTheme(presentation.colors, nil, presentation.bubbled, presentation.fontSize, .init(wallpaper: .init(wallpaper), associated: nil), NSSize(width: 100, height: 140))
    }

    private var wallpaperPhase: Int {
        let loomTheme = (context as? LoomUIContextProviding)?.loomUI.context.theme
        return loomTheme?.wallpaperProvider?().phase ?? loomTheme?.wallpaperPhase ?? 0
    }

    private func loadTiles(_ tiles: [Tile], custom: Tile?, installedTheme: String, stickerFiles: LoomStickerFiles?) -> Value {
        themeGeneration += 1
        wallpapers.removeAll(keepingCapacity: true)
        var assets: [String: NSImage] = [:]
        let phase = wallpaperPhase
        let customValue = custom.map { tile in
            wallpapers[tile.id] = tile.wallpaper
            return Self.tileValue(tile, revision: themeGeneration, phase: phase, images: &assets, stickerFiles: stickerFiles)
        }
        let tileValues = tiles.map { tile in
            wallpapers[tile.id] = tile.wallpaper
            return Self.tileValue(tile, revision: themeGeneration, phase: phase, images: &assets, stickerFiles: stickerFiles)
        }
        images = assets
        return record(loaded: true, custom: customValue ?? .null, installedTheme: installedTheme, tiles: tileValues)
    }

    private func record(loaded: Bool, custom: Value = .null, installedTheme: String = "", tiles: [Value] = []) -> Value {
        .record([
            "ready": .bool(true), "loaded": .bool(loaded), "boostLevel": .int(Int(boostLevel)), "requiredLevel": .int(Int(requiredLevel)),
            "badgeWidth": .double(Double(badge.systemSize.width)),
            "iconWidth": .double(Double(TelegramThemeHooks.shared.image(.iconAttachPhoto).size.width)),
            "custom": custom, "installedTheme": .string(installedTheme), "tiles": .list(tiles),
        ])
    }

    private static func tileValue(_ tile: Tile, revision: Int, phase: Int, images: inout [String: NSImage], stickerFiles: LoomStickerFiles?) -> Value {
        var fields: [String: Value] = [
            "id": .string(tile.id), "emoji": .string(tile.emoji), "sticker": .string(""), "image": .string(""),
            "colors": .list([]), "rotation": .int(0), "phase": .int(phase),
            "blend": .bool(false), "intensity": .int(100),
        ]
        if let sticker = tile.sticker, let stickerFiles {
            fields["sticker"] = .string(stickerFiles.register(sticker.file._parse()))
        }
        let colors: [NSColor]
        switch tile.presentation.backgroundMode {
        case let .color(color):
            colors = [color]
        case let .gradient(gradient, rotation):
            colors = gradient
            fields["rotation"] = .int(Int(rotation ?? 0))
        case let .background(image, intensity, patternColors, rotation, _):
            colors = patternColors ?? []
            let imageName = "channelWallpaper:\(tile.id):\(revision)"
            images[imageName] = image
            let area = NSSize(width: 100, height: 500)
            let fitted = image.size.aspectFitted(area)
            let tiled = colors.count > 1 && fitted.width >= 1 && fitted.width < area.width
            let size = tiled ? fitted : image.size.aspectFilled(area)
            let aligned = area.bounds.focus(size)
            fields["image"] = .string(imageName)
            fields["width"] = .double(Double(size.width))
            fields["height"] = .double(Double(size.height))
            fields["x"] = .double(Double(tiled ? 0 : aligned.minX))
            fields["y"] = .double(Double(colors.isEmpty ? aligned.minY : 140 - aligned.maxY))
            fields["repeat"] = .int(tiled ? Int(ceil(area.width / size.width)) : 1)
            fields["rotation"] = .int(Int(rotation ?? 0))
            fields["blend"] = .bool(colors.count > 1 && !theme.colors.isDark)
            fields["intensity"] = .double(abs(Double(intensity ?? 50)) / 100)
        case .plain, .tiled:
            fields["colors"] = .list([.string("background")])
            return .record(fields)
        }
        fields["colors"] = .list(colors.map { .string(String(format: "#%06x", $0.rgb)) })
        return .record(fields)
    }

    private func importFile(selected: String, reply: @escaping (String, Value) -> Void) {
        guard !filePanelOpen else { return }
        filePanelOpen = true
        importGeneration += 1
        let generation = importGeneration
        importWork.set(nil)
        filePanel(with: photoExts, allowMultiple: false, for: context.window) { [weak self] paths in
            guard let self else { return }
            self.filePanelOpen = false
            guard self.importGeneration == generation, let path = paths?.first else { return }
            let postbox = self.context.account.postbox
            let read = Signal<Data?, NoError> { subscriber in
                let data = fs(path).flatMap { size in
                    size < 10 * 1024 * 1024 ? isolatedImageData(contentsOf: URL(fileURLWithPath: path)) : nil
                }
                subscriber.putNext(data)
                subscriber.putCompletion()
                return EmptyDisposable
            } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
            let load = read |> mapToSignal { data -> Signal<[TelegramMediaImageRepresentation]?, NoError> in
                data.map { importWallpaperImage(postbox: postbox, data: $0) } ?? .single(nil)
            } |> deliverOnMainQueue
            self.importWork.set(load.start(next: { [weak self] representations in
                guard let self, self.importGeneration == generation else { return }
                guard let representations else {
                    reply("invalid", .null)
                    return
                }
                let source = WallpaperSource.custom(self.wallpaper(selected))
                if let preview = WallpaperPreviewController(self.context, wallpaper: .image(representations, settings: WallpaperSettings()), source: source, onComplete: { [weak self] wallpaper in
                    guard let self, self.importGeneration == generation else { return }
                    let cached: Signal<Wallpaper?, NoError> = wallpaper.map { moveWallpaperToCache(postbox: postbox, wallpaper: .init($0)) |> map(Optional.init) } ?? .single(nil)
                    self.importWork.set((cached |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
                        guard let self, self.importGeneration == generation else { return }
                        self.importedWallpaper = wallpaper
                        self.importedImages.removeAll()
                        var value: Value = .null
                        if let wallpaper {
                            let tile = Tile(id: "imported", emoji: "", wallpaper: wallpaper, presentation: Self.customPresentation(wallpaper), sticker: nil)
                            value = Self.tileValue(tile, revision: generation, phase: self.wallpaperPhase, images: &self.importedImages, stickerFiles: nil)
                        }
                        reply("applied", value)
                    }))
                }) {
                    showModal(with: preview, for: self.context.window)
                }
            }))
        }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("channelWallpaper:")
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == "channelWallpaper:boostBadge" {
            update(badge, false)
        } else {
            update((importedImages[name] ?? images[name])?._cgImage, false)
        }
        return nil
    }

    #if DEBUG
    func fixture(tiles: [Tile], custom: Tile?, installedTheme: String, loaded: Bool) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.channelWallpapers])
        libraries.implementSource("channelWallpapers.state") { _, call, update in
            let stickerFiles = (call.origin as? NSView).flatMap { LoomStickerFiles.owner(of: $0) }
            update(loaded ? self.loadTiles(tiles, custom: custom, installedTheme: installedTheme, stickerFiles: stickerFiles) : self.record(loaded: false))
            return {}
        }
        return libraries
    }
    #endif
}
