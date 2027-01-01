import ChatMessageContent
import Foundation
import FoundationUtils
import ColorPalette
import InputDataUI
import LoomApp
import LoomTelegramAPI
import Colors
import TelegramUtils
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import ThemeSettings

private let wallpaperPreviewImageBoundingSize = NSMakeSize(max(WallpaperDimensions.width, WallpaperDimensions.height), max(WallpaperDimensions.width, WallpaperDimensions.height))

private extension Wallpaper {
    var previewMetadata: (galleryKind: String, initialKind: String, fileId: Int64?, canPreview: Bool) {
        switch self {
        case .none: ("default", "builtin", nil, false)
        case .builtin: ("builtin", "builtin", nil, false)
        case .color: ("color", "color", nil, true)
        case .gradient: ("gradient", "gradient", nil, true)
        case let .file(_, file, _, pattern, _): (pattern ? "pattern" : "photo", "file", file.fileId.id, true)
        case .image: ("photo", "image", nil, true)
        case .custom: ("custom", "builtin", nil, false)
        case .emoticon: ("emoticon", "builtin", nil, false)
        }
    }
}

private extension AccountContextProtocol {
    var wallpaperPhase: Int {
        let theme = (self as? LoomUIContextProviding)?.loomUI.context.theme
        return theme?.wallpaperProvider?().phase ?? theme?.wallpaperPhase ?? 0
    }
}

final class ChannelWallpapersHost: LoomAppDataHost, LoomBoundLibrary {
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
    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = LoomChainedImageSource(prefix: "channelWallpaper:") { [self] in importedImages[$0] ?? images[$0] }
    }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("wallpapers") { self } }
    func finish(_ result: Value) { if let id = result.asString { picked(wallpaper(id)) } }
    private func wallpaper(_ id: String) -> TelegramWallpaper? { id == "imported" ? importedWallpaper : wallpapers[id] }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        guard case let .channelWallpapersImportFile(selected, event) = request.fields else { return importer.cancel() }
        importer.choose(context) { [weak self] wallpaper in
            guard let self else { return }
            guard let wallpaper else { return call.send(event, [.string("invalid"), .null]) }
            let revision = self.importer.revision, source = WallpaperSource.custom(self.wallpaper(selected))
            let complete: (TelegramWallpaper?) -> Void = { [weak self] result in
                let presentation = result.map(Self.customPresentation)
                Queue.mainQueue().async { [weak self] in
                    guard let self, self.importer.revision == revision else { return }
                    self.importedWallpaper = result
                    self.importedImages.removeAll()
                    let value = presentation.map { self.tile("imported", $0, phase: self.context.wallpaperPhase) }
                    call.send(event, [.string("applied"), value ?? .null])
                }
            }
            LoomScreens.present("wallpaper.preview", context: self.context, native: ["wallpaper": wallpaper, "source": source, "complete": complete])
        }
    }

    func observe(_: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let installed: Signal<TelegramWallpaper?, NoError> = selected.0
            ? .single(selected.1) : context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)) |> map { ($0 as? CachedChannelData)?.wallpaper }
        update(record(loaded: false))
        let themes = accountChatThemes(for: context) |> mapToSignal { [context] themes in
            context.diceCache.animatedEmojies(for: Set(themes.map { $0.0.id })) |> map { (themes, $0) }
        }
        let entries = combineLatest(themes, installed) |> deliverOn(resourcesQueue) |> map { pair, wallpaper in
            let custom: TelegramPresentationTheme?
            switch wallpaper {
            case .file?, .image?: custom = wallpaper.map(Self.customPresentation)
            default: custom = nil
            }
            return (pair, wallpaper, custom)
        }
        return (entries |> deliverOnMainQueue).start(next: { [weak self] themesAndStickers, installed, presentation in
            guard let self else { return }
            let (themes, stickers) = themesAndStickers
            self.themeGeneration += 1
            self.wallpapers.removeAll(keepingCapacity: true)
            self.images.removeAll(keepingCapacity: true)
            let phase = self.context.wallpaperPhase, files = call.ownerScreen?.stickerFiles
            var installedTheme = ""
            if case let .emoticon(emoji)? = installed { installedTheme = "theme-" + emoji }
            if presentation != nil { self.wallpapers["custom"] = installed }
            let custom = presentation.map { self.tile("custom", $0, phase: phase) } ?? .null
            let tiles = themes.map { item, presentation in
                let id = "theme-" + item.id
                self.wallpapers[id] = item.wallpaper
                let sticker = stickers[item.id].flatMap { files?.register($0.file._parse()) }
                return self.tile(id, presentation, phase: phase, emoji: item.id, sticker: sticker ?? "")
            }
            update(self.record(loaded: true, custom: custom, installedTheme: installedTheme, tiles: tiles))
        }).dispose
    }

    private func record(loaded: Bool, custom: Value = .null, installedTheme: String = "", tiles: [Value] = []) -> Value {
        .record([
            "ready": true, "loaded": .bool(loaded), "boostLevel": .int(Int(boostLevel)),
            "iconWidth": .double(Double(themeImage(.iconAttachPhoto).size.width)), "dark": .bool(theme.colors.isDark),
            "custom": custom, "installedTheme": .string(installedTheme), "tiles": .list(tiles),
        ])
    }

    private static func customPresentation(_ wallpaper: TelegramWallpaper) -> TelegramPresentationTheme {
        let p = theme
        return generateTheme(palette: p.colors, cloudTheme: nil, bubbled: p.bubbled, fontSize: p.fontSize,
                             wallpaper: .init(wallpaper: .init(wallpaper), associated: nil), backgroundSize: NSSize(width: 100, height: 140))
    }

    private func tile(_ id: String, _ presentation: TelegramPresentationTheme, phase: Int, emoji: String = "", sticker: String = "") -> Value {
        var fields: [String: Value] = ["id": .string(id), "emoji": .string(emoji), "sticker": .string(sticker), "image": "", "phase": .int(phase)]
        var colors: [LoomColor] = [], rotation: Int32?
        switch presentation.backgroundMode {
        case .plain, .tiled: fields["plain"] = true
        case let .color(color): colors = [color]
        case let .gradient(values, angle): (colors, rotation) = (values, angle)
        case let .background(image, intensity, values, angle):
            (colors, rotation) = (values ?? [], angle)
            let imported = id == "imported"
            let name = "channelWallpaper:\(id):\(imported ? importer.revision : themeGeneration)"
            if imported { importedImages[name] = image.cgImage } else { images[name] = image.cgImage }
            fields["image"] = .string(name)
            fields["imageWidth"] = .double(Double(image.size.width))
            fields["imageHeight"] = .double(Double(image.size.height))
            fields["intensity"] = intensity.map { .int(Int($0)) } ?? .null
        }
        fields["colors"] = .list(colors.map { .int(Int(PlatformColor($0).rgb)) })
        fields["rotation"] = .int(Int(rotation ?? 0))
        return .record(fields)
    }
}

final class WallpaperPickerHost: LoomAppDataHost, LoomBoundLibrary {
    static let imagePrefix = "wallpaperPicker:"
    let context: any AccountContextProtocol, selected: Wallpaper, source: WallpaperSource, onComplete: ((TelegramWallpaper?) -> Void)?
    private let importer = WallpaperImport()
    private var choices: [String: (wallpaper: Wallpaper, cloud: TelegramWallpaper?, selected: Bool)] = [:]
    private var thumbs: [String: Wallpaper] = [:], palette: ColorPalette = theme.colors

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, selected, source, onComplete) = (context, arguments.native("selected") ?? theme.wallpaper.wallpaper, arguments.native("source") ?? .none, arguments.native("complete"))
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let pipeline = loomNamedPictures([.plain(Self.imagePrefix) { [weak self] name, size, scale, deliver in
            self?.loadThumb(name, size: size, scale: scale, deliver: deliver)
        }])
        screen.images = LoomChainedImageSource(.prefix(Self.imagePrefix), fallback: (context as? LoomUIContextProviding)?.loomImages,
                                               localTransforms: pipeline.appliesTransforms, load: pipeline.loadImage)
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
        case .previewWallpaper(let id): if let item = choices[id], item.wallpaper.previewMetadata.canPreview { showPreview(item.wallpaper, cloud: item.cloud) }
        case .applyWallpaper(let id):
            guard let item = choices[id], !item.wallpaper.previewMetadata.canPreview else { return }
            if case let .chat(peer) = source { _ = (context.engine.changeChatWallpaper(peerId: peer.id, wallpaper: nil, forBoth: false) |> deliverOnMainQueue).start(error: { [context] _ in LoomAppUI.toast(L.unscoped.unknownError, for: context.window) }) }
            else { _ = updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { $0.updateWallpaper { $0.with(\.wallpaper, item.wallpaper) }.saveDefaultWallpaper() }).start() }
        case .deleteWallpaper(let id):
            guard let item = choices[id], let cloud = item.cloud, !item.selected, item.wallpaper != .none, item.wallpaper != .builtin else { return }
            _ = TelegramCore.deleteWallpaper(account: context.account, wallpaper: cloud).start()
        default: break
        }
    }

    private func showPreview(_ wallpaper: Wallpaper, cloud: TelegramWallpaper?) {
        let source: WallpaperSource = if case .none = self.source, let cloud { .gallery(cloud) } else { self.source }
        LoomScreens.present("wallpaper.preview", context: context, native: ["wallpaper": wallpaper, "source": source, "complete": onComplete as Any])
    }

    func observe(_: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        combineLatest(queue: .mainQueue(), context.engine.themes.wallpapers(), appearanceSignal).start(next: { [weak self] wallpapers, appearance in
            guard let self else { return }
            let colors = appearance.presentation.colors
            palette = theme.colors
            choices.removeAll(keepingCapacity: true)
            thumbs.removeAll(keepingCapacity: true)
            var items: [Value] = [], seen: [String: Int] = [:]
            func append(_ fixed: String?, _ wallpaper: Wallpaper, cloud: TelegramWallpaper? = nil) {
                let current = self.selected.isSemanticallyEqual(to: wallpaper)
                guard fixed != nil || !current else { return }
                var base = "", thumb = ""
                var fields: [String: Value] = ["kind": .string(wallpaper.previewMetadata.galleryKind), "cloud": .bool(cloud != nil),
                                               "selected": .bool(current), "colors": [], "rotation": 0]
                switch wallpaper {
                case .builtin:
                    if case let .builtin(settings)? = cloud { base = "builtin-\(settings.colors.map(String.init).joined(separator: "-"))" }
                    thumb = "wallpaperPicker:builtin"
                case let .image(reps, _):
                    base = "image-\(reps.last?.resource.id.stringRepresentation ?? "")"
                    if let rep = largestImageRepresentation(reps) { thumb = "wallpaperPicker:image-\(rep.resource.id.stringRepresentation)" }
                case let .file(_, file, settings, isPattern, _):
                    guard fixed != nil || !isPattern || !settings.colors.isEmpty else { return }
                    if case let .file(record)? = cloud { base = "file-\(record.id)" }
                    let rgb = settings.colors.map(String.init).joined(separator: ",")
                    let tone = isPattern ? "-\(colors.isDark ? "d" : "l")" : ""
                    thumb = "wallpaperPicker:file-\(file.fileId.id)-\(isPattern ? 1 : 0)-\(settings.intensity ?? -1)-\(settings.rotation ?? 0)-\(rgb)\(tone)"
                case let .color(color):
                    base = "color-\(color)"
                    fields["colors"] = [.int(Int(color))]
                case let .gradient(key, values, rotation):
                    base = "gradient-\(key ?? 0)-\(values.map(String.init).joined(separator: "-"))"
                    fields["colors"] = .list(values.map { .int(Int($0)) })
                    fields["rotation"] = .int(Int(rotation ?? 0))
                case let .emoticon(key):
                    base = "emoji-\(key)"
                    fields["emoticon"] = .string(key)
                default: break
                }
                let id = fixed ?? "cloud-\(base)-\(seen[base, default: 0])"
                if fixed == nil { seen[base, default: 0] += 1 }
                self.choices[id] = (wallpaper, cloud, current)
                if !thumb.isEmpty { self.thumbs[thumb] = wallpaper }
                fields["id"] = .string(id)
                fields["thumb"] = .string(thumb)
                items.append(.record(fields))
            }
            let fallback = Wallpaper.color((colors.accent.argb != colors.basicAccent.argb ? colors.basicAccent : colors.basicAccent.lighter(amount: 0.25)).argb)
            let primary: Wallpaper = if case .gradient = selected { selected } else { fallback }
            append("default", .none)
            append("accent", primary)
            switch selected {
            case .none, .color, .gradient: break
            default:
                append("selection", selected, cloud: wallpapers.first { Wallpaper($0).isSemanticallyEqual(to: self.selected) })
            }
            for cloud in wallpapers { append(nil, Wallpaper(cloud), cloud: cloud) }
            update(["ready": true, "items": .list(items), "phase": .int(context.wallpaperPhase)])
        }).dispose
    }

    private func loadThumb(_ name: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomNamedPictures.Deliver) -> (() -> Void)? {
        guard let wallpaper = thumbs[name], size.width > 0, size.height > 0 else { return nil }
        let account = context.account, arguments: TransformImageArguments, rendered: Signal<(LoomPixelImage, Bool, Bool), NoError>
        switch wallpaper {
        case .builtin:
            arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: CGSize(), boundingSize: size)
            rendered = WallpaperUploadRendering.render(settingsBuiltinWallpaperImage(scale: scale), arguments)
        case let .image(reps, _):
            guard let largest = largestImageRepresentation(reps) else { return nil }
            arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: largest.dimensions.size.aspectFilled(size), boundingSize: size)
            rendered = WallpaperUploadRendering.render(chatWallpaper(account: account, representations: reps, mode: .thumbnail, isPattern: false, scale: scale, palette: palette), arguments)
        case let .file(slug, file, settings, isPattern, _):
            let rep = WallpaperUploadRendering.representation(file, fallback: PixelDimensions(width: 600, height: 600))
            let emptyColor: TransformImageEmptyColor? = isPattern ? WallpaperUploadRendering.patternThumbnailFill(rgb: settings.colors, intensity: settings.intensity.map { CGFloat($0) / 100.0 } ?? 0.5, rotation: settings.rotation) : nil
            arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: rep.dimensions.size.aspectFilled(isPattern ? NSMakeSize(300, 300) : size), boundingSize: size, emptyColor: emptyColor)
            rendered = WallpaperUploadRendering.render(chatWallpaper(account: account, representations: [rep], file: file, slug: slug, mode: .thumbnail, isPattern: isPattern, scale: scale, palette: palette), arguments)
        default: return nil
        }
        return (rendered |> take(until: { SignalTakeAction(passthrough: true, complete: $0.1) })).start(next: { img, done, _ in deliver(img, done) }).dispose
    }
}

final class WallpaperPreviewHost: LoomAppDataHost, LoomImageSource, LoomBoundLibrary {
    private struct State: Equatable {
        var wallpaper: Wallpaper, intensity: Int32, patternRevision = 0, imageRevision = 0, themeRevision = 0
        var fetching = false, fetchProgress = 0.0
        mutating func progress(_ fetching: Bool, _ fraction: Double) { (self.fetching, fetchProgress) = (fetching, fraction) }
        var colorSettings: WallpaperSettings { if case .image = wallpaper { WallpaperSettings() } else { wallpaper.settings } }
    }

    let context: any AccountContextProtocol, source: WallpaperSource, modalSize: NSSize, initialWallpaper: Wallpaper, onComplete: ((TelegramWallpaper?) -> Void)?
    private lazy var chatPreview = AppActions.perform(.chatPreview, context, .wallpaper)
    private var previewSample: Value?, loadedKey = "", imageSize: NSSize = .zero, isDark = theme.colors.isDark
    private var patterns: [(id: String, wallpaper: Wallpaper)] = [], patternIndex: [String: Int] = [:]
    private var state: State { didSet { states.set(state) } }
    private var loadedImage: LoomPixelImage? { didSet { state.imageRevision += 1 } }
    private lazy var states = ValuePromise(state, ignoreRepeated: true)
    private let imageDisposable = MetaDisposable(), statusDisposable = MetaDisposable()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let wallpaper: Wallpaper = arguments.native("wallpaper"), let source: WallpaperSource = arguments.native("source"),
              let document = try? LoomScreenSource.bundled(id: "wallpaper.preview", bundle: .module).bundledDocument() else { return nil }
        let runtime = Rules(document: document, trust: .app), frame = context.window.frame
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
            if self.previewSample != sample {
                self.previewSample = sample
                chatPreview.update(messages: settingsPreviewMessages(sample), bubbled: true, presentation: theme)
            }
            return CGSize(width: width, height: chatPreview.height(width: width))
        }
    }

    private var chat: EnginePeer? {
        if case let .chat(peer) = source { peer } else { nil }
    }

    func observe(_: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        refreshMedia(synchronous: true)
        let disposables = DisposableSet()
        disposables.add((context.engine.themes.wallpapers() |> deliverOnMainQueue).start(next: { [weak self] wallpapers in
            guard let self else { return }
            patterns.removeAll(keepingCapacity: true)
            patternIndex.removeAll(keepingCapacity: true)
            for case let .file(file) in wallpapers where file.isPattern {
                let id = String(file.file.fileId.id)
                guard patternIndex[id] == nil else { continue }
                patternIndex[id] = patterns.count
                patterns.append((id, Wallpaper(.file(file))))
            }
            state.patternRevision += 1
        }))
        disposables.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self else { return }
            let changed = isDark != appearance.presentation.colors.isDark
            isDark = appearance.presentation.colors.isDark
            previewSample = nil
            state.themeRevision += 1
            if changed { refreshMedia(force: true) }
        }))
        disposables.add((states.get() |> deliverOnMainQueue).start(next: { [weak self] in if let self { update(record($0)) } }))
        return disposables.dispose
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        let current = state.wallpaper, settings = current.settings
        func colored(_ colors: [UInt32], _ rotation: Int32?, intensity: Int32? = nil) -> Wallpaper {
            guard case .file = current else { return colors.count == 1 ? .color(colors[0]) : .gradient(nil, colors, rotation) }
            return current.withUpdatedSettings(WallpaperSettings(blur: settings.blur, motion: settings.motion, colors: colors, intensity: intensity ?? settings.intensity, rotation: rotation))
        }
        var next = state
        switch request.fields {
        case .wallpaperPreviewToggleBlur: next.wallpaper = current.withUpdatedBlurrred(!current.isBlurred)
        case .wallpaperPreviewSetColors(let values, let degrees):
            let colors = values.compactMap { $0.asInt.flatMap(UInt32.init(exactly:)) }
            guard colors.count == values.count else { return }
            next.wallpaper = colored(colors, degrees.flatMap(Int32.init(exactly:)))
        case .wallpaperPreviewRotate(let degrees):
            let colors = state.colorSettings.colors
            if !colors.isEmpty { state.wallpaper = colored(colors, degrees.map { Int32(clamping: $0) }) }
            return
        case .wallpaperPreviewSelectPattern(let id):
            if id.isEmpty || id == "none" {
                guard case .file = current, let first = settings.colors.first else { return }
                next.wallpaper = settings.colors.count == 1 ? .color(first) : .gradient(nil, settings.colors, nil)
            } else {
                guard let index = patternIndex[id] else { return }
                let colors: [UInt32]
                switch current {
                case .gradient: colors = settings.colors.map { $0 | 0xff000000 }
                case .color, .file: colors = settings.colors
                default: return
                }
                next.wallpaper = patterns[index].wallpaper.withUpdatedSettings(WallpaperSettings(colors: colors, intensity: state.intensity, rotation: settings.rotation))
            }
        case .wallpaperPreviewSetIntensity(let value):
            guard let value = Int32(exactly: value), value != state.intensity else { return }
            next.intensity = value
            if case .file(_, _, _, true, _) = current { next.wallpaper = colored(settings.colors, settings.rotation, intensity: value) }
        case .wallpaperPreviewApply(let forBoth): return apply(forBoth: forBoth)
        default: return
        }
        state = next
        refreshMedia()
    }

    private func apply(forBoth: Bool) {
        let current = state.wallpaper, context = context, engine = context.engine, accountManager = context.sharedContext.accountManager, source = source, onComplete = onComplete
        let fileId = current.previewMetadata.fileId
        let isSame = fileId == initialWallpaper.previewMetadata.fileId && (fileId != nil || current.settings.colors == initialWallpaper.settings.colors)
        let message: (id: EngineMessage.Id, settings: WallpaperSettings)? = if case let .message(id) = source { (id, current.settings) } else { nil }
        if case .custom = source {
            _ = (cropAndCache(current) |> take(1)).start(next: { onComplete?($0.cloudWallpaper) })
        } else if let peerId = chat?.id ?? message?.id.peerId {
            _ = (updateThemeInteractivetly(accountManager: accountManager, f: { $0.withUpdatedBubbled(true) }) |> deliverOnMainQueue).start(completed: {
                if case let .image(representations, settings) = current {
                    engine.account.pendingPeerMediaUploadManager.add(peerId: peerId, content: .wallpaper(wallpaper: .image(representations, settings), forBoth: forBoth))
                } else { _ = (engine.changeChatWallpaper(peerId: peerId, wallpaper: current.cloudWallpaper, forBoth: forBoth, from: isSame ? message : nil) |> deliverOnMainQueue).start(error: { _ in LoomAppUI.toast(L.unscoped.unknownError, for: context.window) }) }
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
        let metadata = s.wallpaper.previewMetadata, hasPattern = metadata.galleryKind == "pattern", colors = s.colorSettings, chat = chat?._asPeer()
        let slug: String = if case let .file(value, _, _, _, _) = s.wallpaper { value } else { "" }
        let isCustom: Bool = if case .custom = source { true } else { false }
        let initial = initialWallpaper.previewMetadata
        let service = WallpaperUploadRendering.serviceColor(s.wallpaper, image: loadedImage)
        let selected = service.darker(), both = theme.chatServiceItemColor.darker()
        func hex(_ color: PlatformColor) -> Value { .string(color.withAlphaComponent(1).hexString.lowercased()) }
        return [
            "ready": true, "wallpaperKind": .string(metadata.canPreview ? metadata.galleryKind : "builtin"),
            "argb": .list(colors.colors.map { .int(Int($0)) }), "rotation": colors.rotation.map { .int(Int($0)) } ?? .null,
            "wallpaperIntensity": s.wallpaper.settings.intensity.map { .int(Int($0)) } ?? .null, "slug": .string(slug),
            "linkPrefix": .string(context.meUrlPrefix), "patternImage": .string(loadedImage != nil ? "wpLoaded:\(s.imageRevision)" : ""),
            "invert": .bool(isDark), "previewKey": .string("\(s.themeRevision)"),
            "isBlurred": .bool(s.wallpaper.isBlurred), "hasPattern": .bool(hasPattern), "initialKind": .string(initial.initialKind),
            "initialPattern": .bool(initial.galleryKind == "pattern"),
            "chatPeerName": (chat?.compactDisplayTitle).map(Value.string) ?? .null, "chatPeerIsUser": .bool(chat?.isUser == true),
            "premium": .bool(context.isPremium), "custom": .bool(isCustom), "fetching": .bool(s.fetching),
            "fetchProgress": .double(s.fetchProgress), "pillTint": hex(service), "pillTintAlpha": .double(Double(service.alpha)),
            "pillTintSelected": hex(selected), "pillTintSelectedAlpha": .double(Double(selected.alpha)),
            "forBothTintSelected": hex(both), "forBothTintSelectedAlpha": .double(Double(both.alpha)),
            "patterns": .list(patterns.enumerated().map { index, pattern in
                ["id": .string(pattern.id), "selected": .bool(hasPattern && pattern.wallpaper.isSemanticallyEqual(to: s.wallpaper)), "index": .int(index)]
            }), "intensity": .int(Int(s.intensity)),
        ]
    }

    private func cropAndCache(_ wallpaper: Wallpaper) -> Signal<Wallpaper, NoError> {
        let keepsAspect: Bool = if case .image = wallpaper { source.keepsImageAspect } else { false }
        let rect = keepsAspect ? imageSize.bounds : imageSize.bounds.focus(WallpaperDimensions.aspectFitted(imageSize))
        return WallpaperUploadRendering.cropWallpaperIfNeeded(wallpaper, account: context.account, rect: rect)
            |> mapToSignal { [context] in moveWallpaperToCache(engine: context.engine, wallpaper: $0) }
    }

    private func refreshMedia(synchronous: Bool = false, force: Bool = false) {
        let wallpaper = state.wallpaper, isDark = theme.colors.isDark
        let key: String, reps: [TelegramMediaImageRepresentation], file: TelegramMediaFile?, pattern: Bool
        switch wallpaper {
        case let .image(images, s):
            (key, reps, file, pattern) = ("img|\(largestImageRepresentation(images)?.resource.id.stringRepresentation ?? "")|\(s.blur ? 1 : 0)", images, nil, false)
        case let .file(slug, media, s, p, _):
            let full = WallpaperUploadRendering.representation(media, fallback: PixelDimensions(WallpaperDimensions))
            key = "file|\(slug)|\(media.fileId.id)|\(p ? 1 : 0)|\(s.blur ? 1 : 0)|\(isDark ? 1 : 0)|\(p && isDark ? (s.intensity ?? 0) : 0)"
            (reps, file, pattern) = (media.previewRepresentations + [full], media, p)
        default: (key, reps, file, pattern) = ("", [], nil, false)
        }
        let changed = force || key != loadedKey
        loadedKey = key
        guard changed, let largest = largestImageRepresentation(reps) else {
            if changed {
                imageDisposable.set(nil)
                loadedImage = nil
            }
            statusDisposable.set(nil)
            return state.progress(false, 0)
        }
        imageSize = largest.dimensions.size
        let keepsAspect = file == nil && source.keepsImageAspect
        let size = file != nil ? imageSize.aspectFilled(modalSize) : imageSize.fitted(keepsAspect ? wallpaperPreviewImageBoundingSize : WallpaperDimensions)
        let src = chatWallpaper(account: context.account, representations: reps, file: file, mode: file == nil ? .screen : .thumbnail, isPattern: pattern, scale: System.backingScale, isBlurred: wallpaper.settings.blur, synchronousLoad: synchronous, drawPatternOnly: true)
        let args = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
        let intensity = abs(CGFloat(wallpaper.settings.intensity ?? 0)) / 100
        let transformed = WallpaperUploadRendering.render(src, args) |> map { img, _, _ in pattern && isDark ? generateDarkPatternMask(img, intensity: intensity) : img } |> deliverOnMainQueue
        imageDisposable.set(transformed.start(next: { [weak self] in self?.loadedImage = $0 }))
        let status = context.engine.resources.status(resource: EngineMediaResource(largest.resource), approximateSynchronousValue: synchronous)
        statusDisposable.set((status |> deliverOnMainQueue).start(next: { [weak self] value in
            switch value {
            case let .Fetching(_, progress), let .Paused(progress): self?.state.progress(true, Double(progress))
            case .Local: self?.state.progress(false, 1)
            case .Remote: break
            }
        }))
    }

    func handles(_ name: String) -> Bool { name.hasPrefix("wpLoaded:") || name.hasPrefix("wpPat:") }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("wpLoaded:") { update(loadedImage, false); return nil }
        let parts = name.split(separator: ":")
        guard name.hasPrefix("wpPat:"), parts.count > 1, let index = patternIndex[String(parts[1])],
              case let .file(_, file, _, _, _) = patterns[index].wallpaper else {
            update(nil, false); return nil
        }
        let s = max(1, scale), bounding = size.width > 0 && size.height > 0 ? size : NSMakeSize(80, 80)
        let rep = WallpaperUploadRendering.representation(file, fallback: PixelDimensions(width: 300, height: 300))
        let args = TransformImageArguments(corners: LoomImageOptions(radius: 12), imageSize: rep.dimensions.size.aspectFilled(NSMakeSize(300, 300)), boundingSize: bounding, emptyColor: WallpaperUploadRendering.patternPreviewFill(argb: state.colorSettings.colors))
        var deliveredFull = false
        (cachedMedia(media: file, arguments: args, scale: s) |> deliverOnMainQueue).start(next: { if let i = $0?.image { update(i, false) }; if $0?.highQuality == true { deliveredFull = true } }).dispose()
        guard !deliveredFull else { return nil }
        let fetch = chatWallpaper(account: context.account, representations: [rep], file: file, mode: .thumbnail, isPattern: true, scale: s)
        let d = (WallpaperUploadRendering.render(fetch, args) |> map { img, _, q in cacheMedia(.init(img, q), media: file, arguments: args, scale: System.backingScale); return img } |> deliverOnMainQueue).start(next: { update($0, true) })
        return LoomImageRequest { d.dispose() }
    }
}
