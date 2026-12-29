import ChatMessageContent
import Foundation
import ColorPalette
import InputDataUI
import LoomCore
import LoomTelegramAPI
import Colors
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import ThemeSettings

private let wallpaperPreviewImageBoundingSize = NSMakeSize(max(WallpaperDimensions.width, WallpaperDimensions.height), max(WallpaperDimensions.width, WallpaperDimensions.height))

private extension Wallpaper {
    var apiGalleryKind: String {
        switch self {
        case .none: "default"
        case .builtin: "builtin"
        case .color: "color"
        case .gradient: "gradient"
        case let .file(_, _, _, pattern, _): pattern ? "pattern" : "photo"
        case .image: "photo"
        case .custom: "custom"
        case .emoticon: "emoticon"
        }
    }
}

private extension AccountContextProtocol {
    var wallpaperPhase: Int {
        let theme = (self as? LoomUIContextProviding)?.loomUI.context.theme
        return theme?.wallpaperProvider?().phase ?? theme?.wallpaperPhase ?? 0
    }
}

final class ChannelWallpapersHost: LoomAppDataHost, LoomImageSource, LoomBoundLibrary {
    private struct Tile { let id, emoji: String; let wallpaper: TelegramWallpaper?; let presentation: TelegramPresentationTheme; let sticker: StickerPackItem? }
    let context: any AccountContextProtocol, peerId: EnginePeer.Id, boostLevel: Int32, selected: (Bool, TelegramWallpaper?)
    private let importer = WallpaperImport()
    private var themeGeneration = 0, wallpapers: [String: TelegramWallpaper] = [:], images: [String: LoomPixelImage] = [:]
    private var importedWallpaper: TelegramWallpaper?, importedImages: [String: LoomPixelImage] = [:]

    private let picked: (TelegramWallpaper?) -> Void

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId: EnginePeer.Id = arguments.native("peerId"), let level: Int32 = arguments.native("level"),
              let selected: (Bool, TelegramWallpaper?) = arguments.native("selected"), let picked: (TelegramWallpaper?) -> Void = arguments.native("callback") else { return nil }
        (self.context, self.peerId, boostLevel, self.selected, self.picked) = (context, peerId, level, selected, picked)
    }
    func bind(_ screen: inout LoomScreenConfiguration) { screen.images = self }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("wallpapers") { self } }
    func finish(_ result: Value) { if let id = result.asString { picked(wallpaper(id)) } }
    private func wallpaper(_ id: String) -> TelegramWallpaper? { id == "imported" ? importedWallpaper : wallpapers[id] }
    func perform(_ request: LoomActionRequest, call: LoomCall) {
        if case let .channelWallpapersImportFile(selected, event) = request.fields { importFile(selected: selected, event: event, call: call) } else { importer.cancel() }
    }

    private static func customPresentation(_ wallpaper: TelegramWallpaper) -> TelegramPresentationTheme {
        let p = theme
        return generateTheme(palette: p.colors, cloudTheme: nil, bubbled: p.bubbled, fontSize: p.fontSize, wallpaper: .init(wallpaper: .init(wallpaper), associated: nil), backgroundSize: NSSize(width: 100, height: 140))
    }

    func observe(_: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let installed: Signal<TelegramWallpaper?, NoError> = selected.0
            ? .single(selected.1) : context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)) |> map { ($0 as? CachedChannelData)?.wallpaper }
        update(record(loaded: false))
        let themes = accountChatThemes(for: context) |> mapToSignal { [context] themes in
            context.diceCache.animatedEmojies(for: Set(themes.map { $0.0.id })) |> map { (themes, $0) }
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
            let phase = self.context.wallpaperPhase, stickerFiles = call.ownerScreen?.stickerFiles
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

    private func importFile(selected: String, event: String, call: LoomCall) {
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
                        return Self.tileValue(tile, revision: revision, phase: self.context.wallpaperPhase, images: &self.importedImages, stickerFiles: nil)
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
            "iconWidth": .double(Double(themeImage(.iconAttachPhoto).size.width)), "dark": .bool(theme.colors.isDark),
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

private struct WallpaperChoice {
    let id: String, wallpaper: Wallpaper, cloud: TelegramWallpaper?, selected, isDark: Bool
    var kind: String { wallpaper.apiGalleryKind }
    var canPreview: Bool { ["photo", "pattern", "color", "gradient"].contains(kind) }
    var colors: [Int] { kind == "color" || kind == "gradient" ? wallpaper.settings.colors.map(Int.init) : [] }
    var rotation: Int { kind == "gradient" ? Int(wallpaper.settings.rotation ?? 0) : 0 }
    var thumb: String {
        switch wallpaper {
        case .builtin: return "wallpaperPicker:builtin"
        case let .image(representations, _):
            guard let largest = largestImageRepresentation(representations) else { return "" }
            return "wallpaperPicker:image-\(largest.resource.id.stringRepresentation)"
        case let .file(_, file, settings, isPattern, _):
            let colors = settings.colors.map(String.init).joined(separator: ",")
            let tone = isPattern ? "-\(isDark ? "d" : "l")" : ""
            return "wallpaperPicker:file-\(file.fileId.id)-\(isPattern ? 1 : 0)-\(settings.intensity ?? -1)-\(settings.rotation ?? 0)-\(colors)\(tone)"
        default: return ""
        }
    }
    var value: Value {
        var fields: [String: Value] = [
            "id": .string(id), "kind": .string(kind), "cloud": .bool(cloud != nil),
            "selected": .bool(selected), "colors": .list(colors.map(Value.int)), "rotation": .int(rotation), "thumb": .string(thumb),
        ]
        if case let .emoticon(emoticon) = wallpaper { fields["emoticon"] = .string(emoticon) }
        return .record(fields)
    }
}

final class WallpaperPickerHost: LoomAppDataHost, LoomBoundLibrary {
    static let imagePrefix = "wallpaperPicker:"
    let context: any AccountContextProtocol, selected: Wallpaper, source: WallpaperSource, onComplete: ((TelegramWallpaper?) -> Void)?
    private let pipeline = LoomImagePipeline(), importer = WallpaperImport()
    private var choices: [String: WallpaperChoice] = [:], thumbs: [String: Wallpaper] = [:], palette: ColorPalette = theme.colors
    let images: LoomImageSource

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, selected, source, onComplete) = (context, arguments.native("selected") ?? theme.wallpaper.wallpaper, arguments.native("source") ?? .none, arguments.native("complete"))
        let pipeline = self.pipeline
        self.images = LoomChainedImageSource(.prefix(Self.imagePrefix), fallback: (context as? LoomUIContextProviding)?.loomImages, localTransforms: pipeline.appliesTransforms) { name, size, scale, options, update in
            pipeline.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        pipeline.register(Self.imagePrefix) { [weak self] name, size, scale, deliver in self?.loadThumb(name, size: size, scale: scale, deliver: deliver) }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = images
        if case .chat = source { screen.meta["analytics"] = "chat.wallpaper" }
    }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("wallpapers") { self } }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .importWallpaper(let event):
            importer.choose(context) { [weak self] wallpaper in
                guard let wallpaper else { return call.send(event, [.string("invalid")]) }
                self?.showPreview(wallpaper, cloud: nil)
            }
        case .cancelWallpaperImport: importer.cancel()
        case .previewWallpaper(let id): if let item = choices[id], item.canPreview { showPreview(item.wallpaper, cloud: item.cloud) }
        case .applyWallpaper(let id):
            guard let item = choices[id], !item.canPreview else { return }
            if case let .chat(peer, _) = source { _ = (context.engine.changeChatWallpaper(peerId: peer.id, wallpaper: nil, forBoth: false) |> deliverOnMainQueue).start(error: { [context] _ in LoomAppUI.toast(L.unscoped.unknownError, for: context.window) }) }
            else { _ = updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { $0.updateWallpaper { $0.with(\.wallpaper, item.wallpaper) }.saveDefaultWallpaper() }).start() }
        case .deleteWallpaper(let id):
            guard let item = choices[id], let cloud = item.cloud, !item.selected, item.kind != "default", item.kind != "builtin" else { return }
            _ = TelegramCore.deleteWallpaper(account: context.account, wallpaper: cloud).start()
        default: break
        }
    }

    private func showPreview(_ wallpaper: Wallpaper, cloud: TelegramWallpaper?) {
        LoomScreens.present("wallpaper.preview", context: context, native: ["wallpaper": wallpaper, "source": cloud.map { source.withWallpaper($0) } ?? source, "complete": onComplete as Any])
    }

    func observe(_: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        combineLatest(queue: .mainQueue(), context.engine.themes.wallpapers(), appearanceSignal).start(next: { [weak self] wallpapers, appearance in
            guard let self else { return }
            let colors = appearance.presentation.colors
            let fallback = Wallpaper.color((colors.accent.argb != colors.basicAccent.argb ? colors.basicAccent : colors.basicAccent.lighter(amount: 0.25)).argb)
            let primary: Wallpaper = if case .gradient = selected { selected } else { fallback }
            var items = [
                WallpaperChoice(id: "default", wallpaper: .none, cloud: nil, selected: selected.isSemanticallyEqual(to: .none), isDark: colors.isDark),
                WallpaperChoice(id: "accent", wallpaper: primary, cloud: nil, selected: selected.isSemanticallyEqual(to: primary), isDark: colors.isDark),
            ]
            switch selected {
            case .none, .color, .gradient: break
            default:
                let cloud = wallpapers.first { Wallpaper($0).isSemanticallyEqual(to: self.selected) }
                items.append(WallpaperChoice(id: "selection", wallpaper: selected, cloud: cloud, selected: true, isDark: colors.isDark))
            }
            var seen: [String: Int] = [:]
            for cloud in wallpapers {
                let wallpaper = Wallpaper(cloud)
                let baseId: String
                switch cloud {
                case let .file(file):
                    guard !file.isPattern || !file.settings.colors.isEmpty else { continue }
                    baseId = "file-\(file.id)"
                case let .builtin(settings): baseId = "builtin-\(settings.colors.map(String.init).joined(separator: "-"))"
                case let .color(color): baseId = "color-\(color)"
                case let .gradient(gradient): baseId = "gradient-\(gradient.id ?? 0)-\(gradient.colors.map(String.init).joined(separator: "-"))"
                case let .image(images, _): baseId = "image-\(images.last?.resource.id.stringRepresentation ?? "")"
                case let .emoticon(emoticon): baseId = "emoji-\(emoticon)"
                }
                guard !selected.isSemanticallyEqual(to: wallpaper) else { continue }
                let occurrence = seen[baseId, default: 0]
                seen[baseId] = occurrence + 1
                items.append(WallpaperChoice(id: "cloud-\(baseId)-\(occurrence)", wallpaper: wallpaper, cloud: cloud, selected: false, isDark: colors.isDark))
            }
            palette = theme.colors
            thumbs = Dictionary(items.compactMap { $0.thumb.isEmpty ? nil : ($0.thumb, $0.wallpaper) }, uniquingKeysWith: { _, latest in latest })
            choices = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            update(["ready": true, "items": .list(items.map(\.value)), "phase": .int(context.wallpaperPhase)])
        }).dispose
    }
    private func loadThumb(_ name: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        guard let wallpaper = thumbs[name], size.width > 0, size.height > 0 else { return nil }
        let account = context.account, arguments: TransformImageArguments, signal: Signal<ImageDataTransformation, NoError>
        switch wallpaper {
        case .builtin:
            arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: CGSize(), boundingSize: size)
            signal = settingsBuiltinWallpaperImage(scale: scale)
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

final class WallpaperPreviewHost: LoomAppDataHost, LoomImageSource, LoomBoundLibrary {
    private struct State: Equatable {
        var wallpaper: Wallpaper, intensity: Int32, patternRevision = 0, fetching = false
        var fetchProgress = 0.0, imageRevision = 0, themeRevision = 0, hasLoadedImage = false
    }

    let context: any AccountContextProtocol, source: WallpaperSource, modalSize: NSSize, initialWallpaper: Wallpaper, onComplete: ((TelegramWallpaper?) -> Void)?
    private lazy var chatPreview = AppActions.perform(.chatPreview, context, .wallpaper)
    private var previewRevision: Int?, previewSample: Value = .null
    private var loadedImage: LoomPixelImage?, loadedKey = "", imageSize: NSSize = .zero
    private var patterns: [Wallpaper] = [], patternById: [String: Wallpaper] = [:]
    private var state: State, isDark = false
    private let states: ValuePromise<State>, statusDisposable = MetaDisposable()
    private let imageDisposable = MetaDisposable()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let wallpaper: Wallpaper = arguments.native("wallpaper"), let source: WallpaperSource = arguments.native("source"),
              let document = try? LoomScreenSource.bundled(id: "wallpaper.preview", bundle: .module).bundledDocument() else { return nil }
        let runtime = LoomRule(document: document, trust: .app), frame = context.window.frame
        var image = CGSize.zero
        if source.keepsImageAspect, case let .image(reps, _) = wallpaper { image = largestImageRepresentation(reps)?.dimensions.size ?? .zero }
        let inputs = [context.bindings.rootNavigation().frame.width, frame.width, frame.height, WallpaperDimensions.width, WallpaperDimensions.height, image.width, image.height]
        guard let size = runtime.run("measureModal", inputs.map { .double(Double($0)) }, reading: "modalSize")?.positivePointSize else { return nil }
        (self.context, self.source, modalSize, onComplete) = (context, source, size, arguments.native("complete"))
        let base: Wallpaper = wallpaper.isSemanticallyEqual(to: theme.wallpaper.wallpaper) ? wallpaper.withUpdatedBlurrred(theme.wallpaper.wallpaper.isBlurred) : wallpaper
        if case let .file(_, _, settings, true, _) = base, settings.colors.isEmpty {
            self.initialWallpaper = base.withUpdatedSettings(settings.withUpdatedColor(0x7fd6e2ee))
        } else { self.initialWallpaper = base }
        state = State(wallpaper: initialWallpaper, intensity: initialWallpaper.settings.intensity ?? 80)
        states = ValuePromise(state, ignoreRepeated: true)
    }
    deinit { imageDisposable.dispose(); statusDisposable.dispose() }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("wallpapers") { self } }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = self
        screen.meta.merge(["width": .double(Double(modalSize.width)), "height": .double(Double(modalSize.height))]) { $1 }
        screen.media = { [weak self] element, _ in element.style.image.hasPrefix("wpPreview:") ? self?.chatPreview?.makeControl() : nil }
        screen.mediaMeasure = { [weak self] element, maxWidth in
            guard let self, element.style.image.hasPrefix("wpPreview:"), let chatPreview = self.chatPreview else { return nil }
            let width = maxWidth.isFinite ? maxWidth : self.modalSize.width
            let sample = element.style.embedState
            if self.previewRevision != self.state.themeRevision || self.previewSample != sample {
                self.previewSample = sample
                chatPreview.update(messages: settingsPreviewMessages(sample), bubbled: true, presentation: theme)
                self.previewRevision = self.state.themeRevision
            }
            return CGSize(width: width, height: chatPreview.height(width: width))
        }
    }

    private var chat: (id: EnginePeer.Id, compactDisplayTitle: String, isUser: Bool)? {
        if case let .chat(peer, _) = source { (peer.id, peer.compactDisplayTitle, peer.isUser) } else { nil }
    }
    private func mutate(_ f: (inout State) -> Void) { f(&state); states.set(state) }
    private static func colorSettings(_ wallpaper: Wallpaper) -> WallpaperSettings {
        if case .image = wallpaper { return WallpaperSettings() }
        return wallpaper.settings
    }
    private static func patternId(_ wallpaper: Wallpaper) -> String? {
        if case let .file(_, file, _, _, _) = wallpaper, let id = file.id?.id { return String(id) }
        return nil
    }

    func observe(_: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        refreshMedia(synchronous: true)
        let disposables = DisposableSet()
        disposables.add((context.engine.themes.wallpapers() |> deliverOnMainQueue).start(next: { [weak self] wallpapers in
            guard let self else { return }
            var seen = Set<String>()
            patterns = wallpapers.compactMap { cloud in
                guard case let .file(file) = cloud, file.isPattern else { return nil }
                let pattern = Wallpaper(cloud)
                return Self.patternId(pattern).map { seen.insert($0).inserted } == true ? pattern : nil
            }
            patternById = Dictionary(uniqueKeysWithValues: patterns.compactMap { pattern in Self.patternId(pattern).map { ($0, pattern) } })
            mutate { $0.patternRevision += 1 }
        }))
        disposables.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self else { return }
            let changed = isDark != appearance.presentation.colors.isDark
            isDark = appearance.presentation.colors.isDark
            mutate { $0.themeRevision += 1 }
            if changed { refreshMedia(force: true) }
        }))
        disposables.add((states.get() |> deliverOnMainQueue).start(next: { [weak self] in if let self { update(record($0)) } }))
        return disposables.dispose
    }

    private func refreshMedia(synchronous: Bool = false, force: Bool = false) {
        let resource = startMedia(for: state.wallpaper, synchronous: synchronous, force: force) { [weak self] hasImage in
            self?.mutate { s in s.hasLoadedImage = hasImage; s.imageRevision += 1 }
        }
        guard let resource else {
            statusDisposable.set(nil)
            return mutate { s in s.fetching = false; s.fetchProgress = 0 }
        }
        statusDisposable.set((context.engine.resources.status(resource: resource, approximateSynchronousValue: synchronous) |> deliverOnMainQueue).start(next: { [weak self] status in
            switch status {
            case let .Fetching(_, progress), let .Paused(progress): self?.mutate { s in s.fetching = true; s.fetchProgress = Double(progress) }
            case .Local: self?.mutate { s in s.fetching = false; s.fetchProgress = 1.0 }
            case .Remote: break
            }
        }))
    }

    private func setColors(_ colors: [UInt32], rotation: Int32?) {
        mutate { s in
            if case let .file(_, _, settings, _, _) = s.wallpaper {
                s.wallpaper = s.wallpaper.withUpdatedSettings(WallpaperSettings(blur: settings.blur, motion: settings.motion, colors: colors, intensity: settings.intensity, rotation: rotation))
            } else if colors.count == 1 { s.wallpaper = .color(colors[0]) } else { s.wallpaper = .gradient(nil, colors, rotation) }
        }
    }

    private func selectPattern(_ id: String) {
        let settings = state.wallpaper.settings
        let updated: Wallpaper
        if id.isEmpty || id == "none" {
            guard case .file = state.wallpaper, let first = settings.colors.first else { return }
            updated = settings.colors.count == 1 ? .color(first) : .gradient(nil, settings.colors, nil)
        } else if let pattern = patternById[id] {
            let colors: [UInt32]
            switch state.wallpaper {
            case .gradient: colors = settings.colors.map { $0 | 0xff000000 }
            case .color, .file: colors = settings.colors
            default: return
            }
            updated = pattern.withUpdatedSettings(WallpaperSettings(colors: colors, intensity: state.intensity, rotation: settings.rotation))
        } else { return }
        mutate { $0.wallpaper = updated }
        refreshMedia()
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        switch request.fields {
        case .wallpaperPreviewToggleBlur:
            mutate { $0.wallpaper = $0.wallpaper.withUpdatedBlurrred(!$0.wallpaper.isBlurred) }
            refreshMedia()
        case .wallpaperPreviewSetColors(let values, let degrees):
            let colors = values.compactMap { $0.asInt.flatMap(UInt32.init(exactly:)) }
            guard colors.count == values.count else { return }
            setColors(colors, rotation: degrees.flatMap(Int32.init(exactly:)))
            refreshMedia()
        case .wallpaperPreviewRotate(let degrees):
            let colors = Self.colorSettings(state.wallpaper).colors
            if !colors.isEmpty { setColors(colors, rotation: degrees.map { Int32(clamping: $0) }) }
        case .wallpaperPreviewSelectPattern(let id): selectPattern(id)
        case .wallpaperPreviewSetIntensity(let value):
            guard let value = Int32(exactly: value), value != state.intensity else { return }
            mutate { s in
                s.intensity = value
                if case let .file(_, _, settings, true, _) = s.wallpaper {
                    s.wallpaper = s.wallpaper.withUpdatedSettings(WallpaperSettings(blur: settings.blur, motion: settings.motion, colors: settings.colors, intensity: value, rotation: settings.rotation))
                }
            }
            refreshMedia()
        case .wallpaperPreviewApply(let forBoth): apply(forBoth: forBoth)
        default: break
        }
    }

    private func apply(forBoth: Bool) {
        let current = state.wallpaper, context = context, engine = context.engine, accountManager = context.sharedContext.accountManager, source = source, onComplete = onComplete
        let messageId: EngineMessage.Id? = if case let .message(id, _) = source { id } else { nil }
        if case .custom = source {
            _ = cropAndCache(current).start(next: { onComplete?($0.cloudWallpaper) })
        } else if let peerId = chat?.id ?? messageId?.peerId {
            _ = (updateThemeInteractivetly(accountManager: accountManager, f: { $0.withUpdatedBubbled(true) }) |> deliverOnMainQueue).start(completed: {
                if case let .image(representations, settings) = current {
                    engine.account.pendingPeerMediaUploadManager.add(peerId: peerId, content: .wallpaper(wallpaper: .image(representations, settings), forBoth: forBoth))
                } else { _ = (engine.changeChatWallpaper(peerId: peerId, wallpaper: current.cloudWallpaper, forBoth: forBoth) |> deliverOnMainQueue).start(error: { _ in LoomAppUI.toast(L.unscoped.unknownError, for: context.window) }) }
                onComplete?(current.cloudWallpaper)
            })
        } else {
            _ = cropAndCache(current).start(next: { wallpaper in
                _ = (updateThemeInteractivetly(accountManager: accountManager, f: { $0.updateWallpaper { $0.with(\.wallpaper, wallpaper) }.saveDefaultWallpaper().withSavedAssociatedTheme().withUpdatedBubbled(true) }) |> deliverOnMainQueue).start(completed: {
                    if let cloud = source.cloudWallpaperToInstall(current) {
                        _ = installWallpaper(account: engine.account, wallpaper: cloud).start()
                        if case .link = source { _ = saveWallpaper(account: engine.account, wallpaper: cloud).start() }
                    }
                    onComplete?(wallpaper.cloudWallpaper)
                })
            })
        }
    }

    private func record(_ s: State) -> Value {
        let kind = s.wallpaper.apiGalleryKind, hasPattern = kind == "pattern", colors = Self.colorSettings(s.wallpaper), chat = chat
        let slug: String = if case let .file(value, _, _, _, _) = s.wallpaper { value } else { "" }
        let isCustom: Bool = if case .custom = source { true } else { false }
        let initialKind: String = switch initialWallpaper {
        case .file: "file"
        case .image: "image"
        case .color, .gradient: initialWallpaper.apiGalleryKind
        default: "builtin"
        }
        let tints = WallpaperUploadRendering.serviceTints(s.wallpaper, loadedImage: loadedImage, presentation: theme)
        return [
            "ready": true, "wallpaperKind": .string(["color", "gradient", "photo", "pattern"].contains(kind) ? kind : "builtin"),
            "argb": .list(colors.colors.map { .int(Int($0)) }), "rotation": colors.rotation.map { .int(Int($0)) } ?? .null,
            "wallpaperIntensity": s.wallpaper.settings.intensity.map { .int(Int($0)) } ?? .null, "slug": .string(slug),
            "linkPrefix": .string(context.meUrlPrefix), "patternImage": .string(s.hasLoadedImage ? "wpLoaded:\(s.imageRevision)" : ""),
            "invert": .bool(isDark), "previewKey": .string("\(s.themeRevision)"),
            "isBlurred": .bool(s.wallpaper.isBlurred), "hasPattern": .bool(hasPattern), "initialKind": .string(initialKind),
            "initialPattern": .bool(initialWallpaper.apiGalleryKind == "pattern"),
            "chatPeerName": (chat?.compactDisplayTitle).map(Value.string) ?? .null, "chatPeerIsUser": .bool(chat?.isUser == true),
            "premium": .bool(context.isPremium), "custom": .bool(isCustom), "fetching": .bool(s.fetching),
            "fetchProgress": .double(s.fetchProgress), "pillTint": .string(tints.tint), "pillTintAlpha": .double(tints.tintAlpha),
            "pillTintSelected": .string(tints.selected), "pillTintSelectedAlpha": .double(tints.selectedAlpha),
            "forBothTintSelected": .string(tints.forBothSelected), "forBothTintSelectedAlpha": .double(tints.forBothSelectedAlpha),
            "patterns": .list(patterns.enumerated().compactMap { index, pattern in
                Self.patternId(pattern).map { ["id": .string($0), "selected": .bool(hasPattern && pattern.isSemanticallyEqual(to: s.wallpaper)), "index": .int(index)] }
            }), "intensity": .int(Int(s.intensity)),
        ]
    }

    private func cropAndCache(_ wallpaper: Wallpaper) -> Signal<Wallpaper, NoError> {
        let keepsAspect: Bool = if case .image = wallpaper { source.keepsImageAspect } else { false }
        let rect = keepsAspect ? imageSize.bounds : imageSize.bounds.focus(WallpaperDimensions.aspectFitted(imageSize))
        return WallpaperUploadRendering.cropWallpaperIfNeeded(wallpaper, account: context.account, rect: rect)
            |> mapToSignal { [context] in moveWallpaperToCache(postbox: context.account.postbox, wallpaper: $0) }
    }

    private func startMedia(for wallpaper: Wallpaper, synchronous: Bool, force: Bool, onImage: @escaping (Bool) -> Void) -> EngineMediaResource? {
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
        return EngineMediaResource(largest.resource)
    }

    func handles(_ name: String) -> Bool { name.hasPrefix("wpLoaded:") || name.hasPrefix("wpPat:") }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("wpLoaded:") { update(loadedImage, false); return nil }
        let parts = name.split(separator: ":")
        guard name.hasPrefix("wpPat:"), parts.count > 1, let pattern = patternById[String(parts[1])], case let .file(_, file, _, _, _) = pattern else {
            update(nil, false); return nil
        }
        let s = max(1, scale), bounding = size.width > 0 && size.height > 0 ? size : NSMakeSize(80, 80)
        let args = TransformImageArguments(corners: LoomImageOptions(radius: 12), imageSize: pattern.dimensions.aspectFilled(NSMakeSize(300, 300)), boundingSize: bounding, emptyColor: WallpaperUploadRendering.patternPreviewFill(argb: Self.colorSettings(state.wallpaper).colors))
        let reps = [WallpaperUploadRendering.representation(file, fallback: PixelDimensions(width: 300, height: 300))]
        var deliveredFull = false
        (cachedMedia(media: file, arguments: args, scale: s) |> deliverOnMainQueue).start(next: { if let i = $0?.image { update(i, false) }; if $0?.highQuality == true { deliveredFull = true } }).dispose()
        guard !deliveredFull else { return nil }
        let fetch = chatWallpaper(account: context.account, representations: reps, file: file, mode: .thumbnail, isPattern: true, scale: s, isBlurred: false, synchronousLoad: false, drawPatternOnly: false)
        let d = (WallpaperUploadRendering.render(fetch, args) |> map { img, _, q in cacheMedia(TransformImageResult(img, q), media: file, arguments: args, scale: System.backingScale); return img } |> deliverOnMainQueue).start(next: { update($0, true) })
        return LoomImageRequest { d.dispose() }
    }
}
