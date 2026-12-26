import Foundation
import ChatMessageContent
import ColorPalette
import FoundationUtils
import InputDataUI
import LoomCore
import Colors
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import ThemeSettings

private let wallpaperPreviewImageBoundingSize = NSMakeSize(max(WallpaperDimensions.width, WallpaperDimensions.height), max(WallpaperDimensions.width, WallpaperDimensions.height))

final class ChannelWallpapersHost: LoomImageSource, LoomBoundLibrary {
    private struct Tile { let id, emoji: String; let wallpaper: TelegramWallpaper?; let presentation: TelegramPresentationTheme; let sticker: StickerPackItem? }
    let context: any AccountContextProtocol, peerId: PeerId, boostLevel: Int32, selected: (Bool, TelegramWallpaper?)
    private let importer = WallpaperImport()
    private var themeGeneration = 0, wallpapers: [String: TelegramWallpaper] = [:], images: [String: LoomPixelImage] = [:]
    private var importedWallpaper: TelegramWallpaper?, importedImages: [String: LoomPixelImage] = [:]

    private let picked: (TelegramWallpaper?) -> Void

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId: PeerId = arguments.native("peerId"), let level: Int32 = arguments.native("level"),
              let selected: (Bool, TelegramWallpaper?) = arguments.native("selected"), let picked: (TelegramWallpaper?) -> Void = arguments.native("callback") else { return nil }
        (self.context, self.peerId, boostLevel, self.selected, self.picked) = (context, peerId, level, selected, picked)
    }
    func bind(_ screen: inout LoomScreenConfiguration) { screen.images = self }
    func finish(_ result: Value) { if let id = result.asString { picked(wallpaper(id)) } }
    private func wallpaper(_ id: String) -> TelegramWallpaper? { id == "imported" ? importedWallpaper : wallpapers[id] }
    func cancelImport() { importer.cancel() }

    private var wallpaperPhase: Int {
        let loomTheme = (context as? LoomUIContextProviding)?.loomUI.context.theme
        return loomTheme?.wallpaperProvider?().phase ?? loomTheme?.wallpaperPhase ?? 0
    }
    private static func customPresentation(_ wallpaper: TelegramWallpaper) -> TelegramPresentationTheme {
        let p = theme
        return generateTheme(palette: p.colors, cloudTheme: nil, bubbled: p.bubbled, fontSize: p.fontSize, wallpaper: .init(wallpaper: .init(wallpaper), associated: nil), backgroundSize: NSSize(width: 100, height: 140))
    }

    func observe(installed: Signal<TelegramWallpaper?, NoError>, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        update(record(loaded: false))
        let themes = accountChatThemes(for: context) |> mapToSignal { [context] themes in
            let emojis = (context as? DiceCacheContextProviding)?.diceCache.animatedEmojies(for: Set(themes.map { $0.0.id })) ?? .single([:])
            return emojis |> map { (themes, $0) }
        }
        return (combineLatest(themes, installed) |> deliverOnMainQueue).start(next: { [weak self] themesAndStickers, installed in
            guard let self else { return }
            let (themes, stickers) = themesAndStickers
            let tiles = themes.map { Tile(id: "theme-" + $0.0.id, emoji: $0.0.id, wallpaper: $0.0.wallpaper, presentation: $0.1, sticker: stickers[$0.0.id]) }
            var custom: Tile?, installedTheme = ""
            if let installed {
                switch installed {
                case .file, .image: custom = Tile(id: "custom", emoji: "", wallpaper: installed, presentation: Self.customPresentation(installed), sticker: nil)
                case let .emoticon(emoji): installedTheme = "theme-" + emoji
                default: break
                }
            }
            self.themeGeneration += 1
            self.wallpapers.removeAll(keepingCapacity: true)
            var assets: [String: LoomPixelImage] = [:]
            let phase = self.wallpaperPhase, stickerFiles = call.ownerScreen?.stickerFiles
            let customValue = custom.map { tile -> Value in
                self.wallpapers[tile.id] = tile.wallpaper
                return Self.tileValue(tile, revision: self.themeGeneration, phase: phase, images: &assets, stickerFiles: stickerFiles)
            }
            let tileValues = tiles.map { tile -> Value in
                self.wallpapers[tile.id] = tile.wallpaper
                return Self.tileValue(tile, revision: self.themeGeneration, phase: phase, images: &assets, stickerFiles: stickerFiles)
            }
            self.images = assets
            update(self.record(loaded: true, custom: customValue ?? .null, installedTheme: installedTheme, tiles: tileValues))
        }).dispose
    }

    func importFile(selected: String, event: String, call: LoomCall) {
        importer.choose(context) { [weak self] wallpaper in
            guard let self else { return }
            guard let wallpaper else { return call.send(event, [.string("invalid"), .null]) }
            let revision = self.importer.revision, source = WallpaperSource.custom(self.wallpaper(selected))
            let complete: (TelegramWallpaper?) -> Void = { [weak self] result in
                guard let self, self.importer.revision == revision else { return }
                self.importer.cache(result, postbox: self.context.account.postbox) { [weak self] in
                    guard let self else { return }
                    self.importedWallpaper = result
                    self.importedImages.removeAll()
                    let value = result.map { wp in
                        let tile = Tile(id: "imported", emoji: "", wallpaper: wp, presentation: Self.customPresentation(wp), sticker: nil)
                        return Self.tileValue(tile, revision: revision, phase: self.wallpaperPhase, images: &self.importedImages, stickerFiles: nil)
                    }
                    call.send(event, [.string("applied"), value ?? .null])
                }
            }
            LoomScreens.present("wallpaper.preview", context: self.context, native: ["wallpaper": wallpaper, "source": source, "complete": complete])
        }
    }

    private func record(loaded: Bool, custom: Value = .null, installedTheme: String = "", tiles: [Value] = []) -> Value {
        .record([
            "ready": true, "loaded": .bool(loaded), "boostLevel": .int(Int(boostLevel)),
            "iconWidth": .double(Double(TelegramThemeHooks.shared.image(.iconAttachPhoto).size.width)), "dark": .bool(theme.colors.isDark),
            "custom": custom, "installedTheme": .string(installedTheme), "tiles": .list(tiles),
        ])
    }

    private static func tileValue(_ tile: Tile, revision: Int, phase: Int, images: inout [String: LoomPixelImage], stickerFiles: LoomStickerFiles?) -> Value {
        var fields: [String: Value] = ["id": .string(tile.id), "emoji": .string(tile.emoji), "sticker": "", "image": "", "colors": [], "rotation": 0, "phase": .int(phase)]
        if let sticker = tile.sticker, let stickerFiles { fields["sticker"] = .string(stickerFiles.register(sticker.file._parse())) }
        switch tile.presentation.backgroundMode {
        case let .color(color): fields["colors"] = .list([.int(Int(PlatformColor(color).rgb))])
        case let .gradient(gradient, rotation):
            fields["colors"] = .list(gradient.map { .int(Int(PlatformColor($0).rgb)) })
            fields["rotation"] = .int(Int(rotation ?? 0))
        case let .background(image, intensity, patternColors, rotation):
            let name = "channelWallpaper:\(tile.id):\(revision)"
            images[name] = image.cgImage
            fields["image"] = .string(name); fields["imageWidth"] = .double(Double(image.size.width)); fields["imageHeight"] = .double(Double(image.size.height))
            fields["colors"] = .list((patternColors ?? []).map { .int(Int(PlatformColor($0).rgb)) }); fields["rotation"] = .int(Int(rotation ?? 0))
            fields["intensity"] = intensity.map { .int(Int($0)) } ?? .null
        case .plain, .tiled: fields["plain"] = true
        }
        return .record(fields)
    }

    func handles(_ name: String) -> Bool { name.hasPrefix("channelWallpaper:") }
    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(importedImages[name] ?? images[name], false); return nil
    }
}

final class WallpaperPickerHost: LoomBoundLibrary {
    static let imagePrefix = "wallpaperPicker:"
    let context: any AccountContextProtocol, selected: Wallpaper, source: WallpaperSource, onComplete: ((TelegramWallpaper?) -> Void)?
    private let pipeline = LoomImagePipeline(), importer = WallpaperImport()
    private var thumbWallpapers: [String: Wallpaper] = [:], palette: ColorPalette = theme.colors
    let images: LoomImageSource

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, selected, source, onComplete) = (context, arguments.native("selected") ?? theme.wallpaper.wallpaper, arguments.native("source") ?? .none, arguments.native("complete"))
        let pipeline = self.pipeline
        self.images = LoomChainedImageSource(.prefix(Self.imagePrefix), fallback: (context as? LoomUIContextProviding)?.loomImages, localTransforms: pipeline.appliesTransforms) { name, size, scale, options, update in
            if let options { return pipeline.loadImage(name, size: size, scale: scale, options: options, update: update) }
            return pipeline.loadImage(name, size: size, scale: scale, update: update)
        }
        pipeline.register(Self.imagePrefix) { [weak self] name, size, scale, deliver in self?.loadThumb(name, size: size, scale: scale, deliver: deliver) }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = images
        if case .chat = source { screen.meta["analytics"] = "chat.wallpaper" }
    }
    var chatPeerId: PeerId? { if case let .chat(peer, _) = source { return peer.id }; return nil }
    func updateThumbs(_ map: [String: Wallpaper]) { palette = theme.colors; thumbWallpapers = map }
    func showPreview(_ wallpaper: Wallpaper, cloud: TelegramWallpaper?) {
        LoomScreens.present("wallpaper.preview", context: context, native: ["wallpaper": wallpaper, "source": cloud.map { source.withWallpaper($0) } ?? source, "complete": onComplete as Any])
    }
    func importFile(_ event: String, _ call: LoomCall) {
        importer.choose(context) { [weak self] wallpaper in
            guard let self else { return }
            guard let wallpaper else { return call.send(event, [.string("invalid")]) }
            self.showPreview(wallpaper, cloud: nil)
        }
    }
    func cancelImport() { importer.cancel() }

    private func loadThumb(_ name: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        guard let wallpaper = thumbWallpapers[name], size.width > 0, size.height > 0 else { return nil }
        let account = context.account, arguments: TransformImageArguments, signal: Signal<ImageDataTransformation, NoError>
        switch wallpaper {
        case .builtin:
            arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: CGSize(), boundingSize: size)
            signal = settingsBuiltinWallpaperImage(account: account, scale: scale)
        case let .image(reps, _):
            guard let largest = largestImageRepresentation(reps) else { return nil }
            arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: largest.dimensions.size.aspectFilled(size), boundingSize: size)
            signal = chatWallpaper(account: account, representations: reps, mode: .thumbnail, isPattern: false, scale: scale, palette: palette)
        case let .file(slug, file, settings, isPattern, _):
            let rep = WallpaperUploadRendering.representation(file, fallback: PixelDimensions(width: 600, height: 600))
            let emptyColor: TransformImageEmptyColor? = isPattern ? WallpaperUploadRendering.patternThumbnailFill(rgb: settings.colors, intensity: settings.intensity.map { CGFloat($0) / 100.0 } ?? 0.5, rotation: settings.rotation) : nil
            arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: rep.dimensions.size.aspectFilled(isPattern ? NSMakeSize(300, 300) : size), boundingSize: size, emptyColor: emptyColor)
            signal = chatWallpaper(account: account, representations: [rep], file: file, slug: slug, mode: .thumbnail, isPattern: isPattern, scale: scale, palette: palette)
        default: return nil
        }
        return (WallpaperUploadRendering.render(signal, arguments) |> take(until: { SignalTakeAction(passthrough: true, complete: $0.1) })).start(next: { img, done, _ in deliver(img, done) }).dispose
    }
}

final class WallpaperPreviewHost: LoomImageSource, LoomBoundLibrary {
    let context: any AccountContextProtocol, source: WallpaperSource, modalSize: NSSize, initialWallpaper: Wallpaper, onComplete: ((TelegramWallpaper?) -> Void)?
    private lazy var chatPreview = WallpaperHooks.shared.makeChatPreview(context)
    private var previewRevision: Int?, previewSample: Value = .null, themeRevision = 0
    private var loadedImage: LoomPixelImage?, loadedKey = "", imageSize: NSSize = .zero
    private var patternById: [String: Wallpaper] = [:], currentColors: [UInt32] = []
    private let imageDisposable = MetaDisposable()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let wallpaper: Wallpaper = arguments.native("wallpaper"), let source: WallpaperSource = arguments.native("source"),
              let document = try? LoomScreenSource.bundled(id: "wallpaper.preview", bundle: .module).bundledDocument() else { return nil }
        let runtime = LoomRuntime(document: document, trust: .app), frame = context.window.frame
        var image = CGSize.zero
        if source.keepsImageAspect, case let .image(reps, _) = wallpaper { image = largestImageRepresentation(reps)?.dimensions.size ?? .zero }
        let inputs = [context.bindings.rootNavigation().frame.width, frame.width, frame.height, WallpaperDimensions.width, WallpaperDimensions.height, image.width, image.height]
        guard runtime.handle("measureModal", inputs.map { .double(Double($0)) }), let size = runtime.pointSize(of: "modalSize") else { return nil }
        (self.context, self.source, modalSize, onComplete) = (context, source, size, arguments.native("complete"))
        let base: Wallpaper = wallpaper.isSemanticallyEqual(to: theme.wallpaper.wallpaper) ? wallpaper.withUpdatedBlurrred(theme.wallpaper.wallpaper.isBlurred) : wallpaper
        if case let .file(_, _, settings, true, _) = base, settings.colors.isEmpty {
            self.initialWallpaper = base.withUpdatedSettings(settings.withUpdatedColor(0x7fd6e2ee))
        } else { self.initialWallpaper = base }
    }
    deinit { imageDisposable.dispose() }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = self
        screen.meta.merge(["width": .double(Double(modalSize.width)), "height": .double(Double(modalSize.height))]) { $1 }
        screen.media = { [weak self] element, _ in element.style.image.hasPrefix("wpPreview:") ? self?.chatPreview?.makeControl() : nil }
        screen.mediaMeasure = { [weak self] element, maxWidth in
            guard let self, element.style.image.hasPrefix("wpPreview:"), let chatPreview = self.chatPreview else { return nil }
            let width = maxWidth.isFinite ? maxWidth : self.modalSize.width
            let sample = element.style.embedState
            if self.previewRevision != self.themeRevision || self.previewSample != sample {
                self.previewSample = sample
                chatPreview.update(messages: settingsPreviewMessages(sample), presentation: theme)
                self.previewRevision = self.themeRevision
            }
            return CGSize(width: width, height: chatPreview.height(width: width))
        }
    }

    func setPatterns(_ map: [String: Wallpaper], colors: [UInt32]) { patternById = map; currentColors = colors }
    func serviceTints(_ wallpaper: Wallpaper) -> (String, Double, String, Double, String, Double) {
        let t = WallpaperUploadRendering.serviceTints(wallpaper, loadedImage: loadedImage, presentation: theme)
        return (t.tint, t.tintAlpha, t.selected, t.selectedAlpha, t.forBothSelected, t.forBothSelectedAlpha)
    }
    func cropAndCache(_ wallpaper: Wallpaper) -> Signal<Wallpaper, NoError> {
        let keepsAspect: Bool = if case .image = wallpaper { source.keepsImageAspect } else { false }
        let rect = keepsAspect ? imageSize.bounds : imageSize.bounds.focus(WallpaperDimensions.aspectFitted(imageSize))
        return WallpaperUploadRendering.cropWallpaperIfNeeded(wallpaper, account: context.account, rect: rect)
            |> mapToSignal { [context] in moveWallpaperToCache(postbox: context.account.postbox, wallpaper: $0) }
    }

    func startMedia(for wallpaper: Wallpaper, synchronous: Bool, force: Bool, onImage: @escaping (Bool) -> Void) -> MediaResource? {
        let isDark = theme.colors.isDark
        let key: String = switch wallpaper {
        case let .image(reps, s): "img|\(largestImageRepresentation(reps)?.resource.id.stringRepresentation ?? "")|\(s.blur ? 1 : 0)"
        case let .file(slug, f, s, p, _): "file|\(slug)|\(f.fileId.id)|\(p ? 1 : 0)|\(s.blur ? 1 : 0)|\(isDark ? 1 : 0)|\(p && isDark ? (s.intensity ?? 0) : 0)"
        default: ""
        }
        if !force && key == loadedKey { return nil }
        loadedKey = key
        let reps: [TelegramMediaImageRepresentation], file: TelegramMediaFile?, pattern: Bool
        switch wallpaper {
        case let .image(images, _): (reps, file, pattern) = (images, nil, false)
        case let .file(_, media, _, isPattern, _):
            let full = WallpaperUploadRendering.representation(media, fallback: PixelDimensions(WallpaperDimensions))
            (reps, file, pattern) = (media.previewRepresentations + [full], media, isPattern)
        default:
            loadedImage = nil; imageDisposable.set(nil); onImage(false); return nil
        }
        guard let largest = largestImageRepresentation(reps) else { return nil }
        imageSize = largest.dimensions.size
        let keepsAspect = file == nil && source.keepsImageAspect
        let size = file != nil ? imageSize.aspectFilled(modalSize) : imageSize.fitted(keepsAspect ? wallpaperPreviewImageBoundingSize : WallpaperDimensions)
        let src = chatWallpaper(account: context.account, representations: reps, file: file, mode: file == nil ? .screen : .thumbnail, isPattern: pattern, scale: System.backingScale, isBlurred: wallpaper.settings.blur, synchronousLoad: synchronous, drawPatternOnly: true)
        let args = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
        let intensity = abs(CGFloat(wallpaper.settings.intensity ?? 0)) / 100
        let transformed = WallpaperUploadRendering.render(src, args) |> map { img, _, _ in pattern && isDark ? generateDarkPatternMask(img, intensity: intensity) : img } |> deliverOnMainQueue
        imageDisposable.set(transformed.start(next: { [weak self] img in self?.loadedImage = img; onImage(true) }))
        return largest.resource
    }

    func handles(_ name: String) -> Bool { name.hasPrefix("wpLoaded:") || name.hasPrefix("wpPat:") }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("wpLoaded:") { update(loadedImage, false); return nil }
        let parts = name.split(separator: ":")
        guard name.hasPrefix("wpPat:"), parts.count > 1, let pattern = patternById[String(parts[1])], case let .file(_, file, _, _, _) = pattern else {
            update(nil, false); return nil
        }
        let s = max(1, scale), bounding = size.width > 0 && size.height > 0 ? size : NSMakeSize(80, 80)
        let args = TransformImageArguments(corners: LoomImageOptions(radius: 12), imageSize: pattern.dimensions.aspectFilled(NSMakeSize(300, 300)), boundingSize: bounding, emptyColor: WallpaperUploadRendering.patternPreviewFill(argb: currentColors))
        let reps = [WallpaperUploadRendering.representation(file, fallback: PixelDimensions(width: 300, height: 300))]
        var deliveredFull = false
        (cachedMedia(media: file, arguments: args, scale: s) |> deliverOnMainQueue).start(next: { if let i = $0?.image { update(i, false) }; if $0?.highQuality == true { deliveredFull = true } }).dispose()
        guard !deliveredFull else { return nil }
        let fetch = chatWallpaper(account: context.account, representations: reps, file: file, mode: .thumbnail, isPattern: true, scale: s, isBlurred: false, synchronousLoad: false, drawPatternOnly: false)
        let d = (WallpaperUploadRendering.render(fetch, args) |> map { img, _, q in cacheMedia(TransformImageResult(img, q), media: file, arguments: args, scale: System.backingScale); return img } |> deliverOnMainQueue).start(next: { update($0, true) })
        return LoomImageRequest { d.dispose() }
    }
}
