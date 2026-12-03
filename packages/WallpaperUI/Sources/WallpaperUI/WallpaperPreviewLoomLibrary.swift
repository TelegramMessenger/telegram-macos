import AlertsUI
import FoundationUtils
import ChatHistoryModel
import Cocoa
import ColorPalette
import CoreGraphics
import ImageDecodeXPC
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramIconsTheme
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import ThemeSettings

struct WallpaperPreviewScreen {
    let libraries: LoomLibraries
    let images: LoomImageSource
    let media: LoomNativeControlFactory
    let mediaMeasure: LoomNativeControlMeasure
    let meta: [String: Value]
}

enum WallpaperPreviewLoomLibrary {
    static func make(context: any AccountContextProtocol, wallpaper: Wallpaper, source: WallpaperSource, onComplete: ((TelegramWallpaper?) -> Void)?, modalSize: NSSize? = nil) -> WallpaperPreviewScreen {
        let resolvedSize = modalSize ?? defaultModalSize(context, wallpaper: wallpaper, source: source)
        let session = Session(context: context, wallpaper: wallpaper, source: source, modalSize: resolvedSize, onComplete: onComplete)
        return WallpaperPreviewScreen(
            libraries: session.makeLibraries(),
            images: WallpaperPreviewImageSource(session: session),
            media: session.makeMedia(),
            mediaMeasure: session.makeMediaMeasure(),
            meta: [
                "width": .double(Double(resolvedSize.width)),
                "height": .double(Double(resolvedSize.height)),
            ]
        )
    }

    static func defaultModalSize(_ context: any AccountContextProtocol, wallpaper: Wallpaper, source: WallpaperSource) -> NSSize {
        let chatSize = NSMakeSize(context.bindings.rootNavigation().frame.width, min(500, context.window.frame.height - 150))
        if source.keepsImageAspect, case let .image(representations, _) = wallpaper, let dimensions = largestImageRepresentation(representations)?.dimensions.size, dimensions.height > 0, dimensions.width * WallpaperDimensions.height > dimensions.height * WallpaperDimensions.width {
            let maxWidth = max(chatSize.width, context.window.frame.width - 100)
            return NSMakeSize(min(maxWidth, floor(dimensions.width * chatSize.height / dimensions.height)), chatSize.height)
        }
        return WallpaperDimensions.aspectFitted(chatSize)
    }

    private struct PreviewState: Equatable {
        var wallpaper: Wallpaper
        var selectedColor: Int
        var forBoth: Bool
        var intensity: Int32
        var patternRevision: Int
        var fetching: Bool
        var fetchProgress: Double
        var imageRevision: Int
        var themeRevision: Int
    }

    private final class Session {
        let context: any AccountContextProtocol
        let source: WallpaperSource
        private lazy var chatPreview = WallpaperHooks.shared.makeChatPreview(context)
        private var previewRevision: Int?
        let modalSize: NSSize
        let initialWallpaper: Wallpaper
        let canShare: Bool
        let onComplete: ((TelegramWallpaper?) -> Void)?

        private let statePromise: ValuePromise<PreviewState>
        private var state: PreviewState
        private var patterns: [Wallpaper] = []
        private var patternById: [String: Wallpaper] = [:]
        private var loadedImage: CGImage?
        private var loadedKey: String = ""
        private var imageSize: NSSize = .zero
        private var currentPresentation: TelegramPresentationTheme = theme

        private let patternsDisposable = MetaDisposable()
        private let imageDisposable = MetaDisposable()
        private let statusDisposable = MetaDisposable()
        private let appearanceDisposable = MetaDisposable()

        init(context: any AccountContextProtocol, wallpaper: Wallpaper, source: WallpaperSource, modalSize: NSSize, onComplete: ((TelegramWallpaper?) -> Void)?) {
            self.context = context
            self.source = source
            self.modalSize = modalSize
            self.onComplete = onComplete

            let baseWallpaper: Wallpaper = wallpaper.isSemanticallyEqual(to: theme.wallpaper.wallpaper)
                ? wallpaper.withUpdatedBlurrred(theme.wallpaper.wallpaper.isBlurred)
                : wallpaper
            let initial: Wallpaper
            switch baseWallpaper {
            case let .file(_, _, settings, isPattern, _):
                if isPattern && settings.colors.isEmpty {
                    let defaultColor: UInt32 = NSColor(rgb: 0xd6e2ee, alpha: 0.5).argb
                    initial = baseWallpaper.withUpdatedSettings(settings.withUpdatedColor(defaultColor))
                } else {
                    initial = baseWallpaper
                }
            default:
                initial = baseWallpaper
            }
            self.initialWallpaper = initial

            switch initial {
            case .color, .gradient, .file:
                self.canShare = true
            default:
                self.canShare = false
            }

            let initialColors = Self.extractColors(initial)
            let initialSelected = max(0, initialColors.count - 1)
            let initialIntensity = initial.settings.intensity ?? 80
            let initialState = PreviewState(
                wallpaper: initial,
                selectedColor: initialSelected,
                forBoth: false,
                intensity: initialIntensity,
                patternRevision: 0,
                fetching: false,
                fetchProgress: 0,
                imageRevision: 0,
                themeRevision: 0
            )
            self.state = initialState
            self.statePromise = ValuePromise(initialState, ignoreRepeated: true)

            startMedia(for: initial, synchronousLoad: true)
        }

        deinit {
            patternsDisposable.dispose()
            imageDisposable.dispose()
            statusDisposable.dispose()
            appearanceDisposable.dispose()
        }

        func makeLibraries() -> LoomLibraries {
            let libraries = LoomLibraries([LoomTelegramLibraries.wallpaperPreview])
            libraries.implementSource("wallpaperPreview.state") { [self] _, _, update in
                observe(update)
            }
            libraries.implementAction("wallpaperPreview.toggleBlur") { [self] _, _ in
                mutate { s in
                    s.wallpaper = s.wallpaper.withUpdatedBlurrred(!s.wallpaper.isBlurred)
                }
                refreshMedia(synchronousLoad: false)
            }
            libraries.implementAction("wallpaperPreview.toggleForBoth") { [self] _, _ in
                mutate { s in
                    s.forBoth.toggle()
                }
            }
            libraries.implementAction("wallpaperPreview.selectColor") { [self] args, _ in
                guard let index = args.first?.asInt else { return }
                let count = Self.extractColors(state.wallpaper).count
                guard index >= 0 && index < count else { return }
                mutate { s in
                    s.selectedColor = index
                }
            }
            libraries.implementAction("wallpaperPreview.addColor") { [self] _, _ in
                var colors = Self.extractColors(state.wallpaper)
                guard !colors.isEmpty && colors.count < 4 else { return }
                let index = max(0, min(state.selectedColor, colors.count - 1))
                let color = colors[index]
                let newRotation: Int32? = colors.count == 1 ? nil : Self.extractRotation(state.wallpaper)
                colors.insert(color, at: index)
                let newIndex = index + 1
                mutate { s in
                    s.wallpaper = Self.updatingColors(s.wallpaper, colors: colors, rotation: newRotation)
                    s.selectedColor = newIndex
                }
                refreshMedia(synchronousLoad: false)
            }
            libraries.implementAction("wallpaperPreview.removeColor") { [self] _, _ in
                var colors = Self.extractColors(state.wallpaper)
                guard colors.count > 1 else { return }
                let index = max(0, min(state.selectedColor, colors.count - 1))
                colors.remove(at: index)
                let newIndex = min(index, colors.count - 1)
                let rotation = colors.count > 1 ? Self.extractRotation(state.wallpaper) : nil
                mutate { s in
                    s.wallpaper = Self.updatingColors(s.wallpaper, colors: colors, rotation: rotation)
                    s.selectedColor = newIndex
                }
                refreshMedia(synchronousLoad: false)
            }
            libraries.implementAction("wallpaperPreview.setColor") { [self] args, _ in
                guard let hex = args.first?.asString, let color = NSColor(hexString: hex) else { return }
                var colors = Self.extractColors(state.wallpaper)
                guard !colors.isEmpty else { return }
                let index = max(0, min(state.selectedColor, colors.count - 1))
                colors[index] = color
                let rotation = Self.extractRotation(state.wallpaper)
                mutate { s in
                    s.wallpaper = Self.updatingColors(s.wallpaper, colors: colors, rotation: rotation)
                }
                refreshMedia(synchronousLoad: false)
            }
            libraries.implementAction("wallpaperPreview.rotate") { [self] _, _ in
                let colors = Self.extractColors(state.wallpaper)
                guard !colors.isEmpty else { return }
                let nextRotation: Int32?
                if colors.count > 2 {
                    nextRotation = nil
                } else if colors.count == 2 {
                    if let current = Self.extractRotation(state.wallpaper) {
                        nextRotation = current + 45 == 360 ? nil : current + 45
                    } else {
                        nextRotation = 45
                    }
                } else {
                    nextRotation = nil
                }
                mutate { s in
                    s.wallpaper = Self.updatingColors(s.wallpaper, colors: colors, rotation: nextRotation)
                }
            }
            libraries.implementAction("wallpaperPreview.openPattern") { [self] _, _ in
                guard !Self.isPatternWallpaper(state.wallpaper), let first = patterns.first else { return }
                applyPatternSelection(first)
            }
            libraries.implementAction("wallpaperPreview.selectPattern") { [self] args, _ in
                let id = args.first?.asString ?? ""
                if id.isEmpty || id == "none" {
                    applyPatternSelection(nil)
                } else if let chosen = patternById[id] {
                    applyPatternSelection(chosen)
                }
            }
            libraries.implementAction("wallpaperPreview.setIntensity") { [self] args, _ in
                guard let raw = args.first?.asDouble ?? args.first?.asInt.map(Double.init) else { return }
                let clamped = Int32(max(0, min(100, Int(raw.rounded()))))
                guard clamped != state.intensity else { return }
                mutate { s in
                    s.intensity = clamped
                    if case let .file(_, _, settings, isPattern, _) = s.wallpaper, isPattern {
                        s.wallpaper = s.wallpaper.withUpdatedSettings(WallpaperSettings(
                            blur: settings.blur,
                            motion: settings.motion,
                            colors: settings.colors,
                            intensity: clamped,
                            rotation: settings.rotation
                        ))
                    }
                }
                refreshMedia(synchronousLoad: false)
            }
            libraries.implementAction("wallpaperPreview.share") { [self] _, _ in
                Self.shareWallpaper(context, state.wallpaper)
            }
            libraries.implementAction("wallpaperPreview.openPremium") { [self] _, _ in
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, nil, true, nil, nil))
            }
            libraries.implementAction("wallpaperPreview.apply") { [self] _, _ in
                applyWallpaper()
            }
            return libraries
        }

        func makeMedia() -> LoomNativeControlFactory {
            { [weak self] element, _ in
                guard let self else { return nil }
                let key = element.style.image
                if key.hasPrefix("wpPreview:") {
                    return self.chatPreview?.makeControl()
                }
                return nil
            }
        }

        func makeMediaMeasure() -> LoomNativeControlMeasure {
            { [weak self] element, maxWidth in
                guard let self, element.style.image.hasPrefix("wpPreview:") else { return nil }
                let width = maxWidth.isFinite ? maxWidth : self.modalSize.width
                let height = self.measurePreviewHeight(width: width)
                return CGSize(width: width, height: height)
            }
        }

        private func observe(_ update: @escaping (Value) -> Void) -> () -> Void {
            let patternSignal = context.engine.themes.wallpapers()
                |> map { wallpapers -> [Wallpaper] in
                    var seen = Set<Int64>()
                    var result: [Wallpaper] = []
                    for wp in wallpapers {
                        if case let .file(file) = wp, file.isPattern {
                            let converted = Wallpaper(wp)
                            if case let .file(_, mediaFile, _, _, _) = converted, let id = mediaFile.id?.id, !seen.contains(id) {
                                seen.insert(id)
                                result.append(converted)
                            }
                        }
                    }
                    return result
                }
                |> deliverOnMainQueue

            patternsDisposable.set(patternSignal.start(next: { [weak self] list in
                guard let self else { return }
                self.patterns = list
                var map: [String: Wallpaper] = [:]
                for wp in list {
                    if let key = Self.patternId(wp) {
                        map[key] = wp
                    }
                }
                self.patternById = map
                self.mutate { s in
                    s.patternRevision += 1
                }
            }))

            appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
                guard let self else { return }
                let darkChanged = self.currentPresentation.colors.isDark != appearance.presentation.colors.isDark
                self.currentPresentation = appearance.presentation
                self.mutate { s in
                    s.themeRevision += 1
                }
                if darkChanged {
                    self.refreshMedia(synchronousLoad: false, force: true)
                }
            }))

            let stateDisp = (statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] current in
                guard let self else { return }
                update(self.record(current))
            })

            return { [weak self] in
                stateDisp.dispose()
                self?.patternsDisposable.dispose()
                self?.appearanceDisposable.dispose()
            }
        }

        private func mutate(_ f: (inout PreviewState) -> Void) {
            f(&state)
            statePromise.set(state)
        }

        private func applyPatternSelection(_ pattern: Wallpaper?) {
            let updated: Wallpaper?
            if let pattern {
                let intensity = state.intensity
                switch state.wallpaper {
                case let .color(color):
                    updated = pattern.withUpdatedSettings(WallpaperSettings(colors: [color], intensity: intensity))
                case let .gradient(_, colors, r):
                    updated = pattern.withUpdatedSettings(WallpaperSettings(
                        colors: colors.map { NSColor(argb: $0).withAlphaComponent(1.0).argb },
                        intensity: intensity,
                        rotation: r
                    ))
                case let .file(_, _, settings, _, _):
                    updated = pattern.withUpdatedSettings(WallpaperSettings(colors: settings.colors, intensity: intensity, rotation: settings.rotation))
                default:
                    updated = nil
                }
            } else {
                switch state.wallpaper {
                case let .file(_, _, settings, _, _):
                    if settings.colors.count == 1, let first = settings.colors.first {
                        updated = .color(first)
                    } else if settings.colors.count > 1 {
                        updated = .gradient(nil, settings.colors, nil)
                    } else {
                        updated = nil
                    }
                default:
                    updated = nil
                }
            }
            guard let updated else { return }
            mutate { s in
                s.wallpaper = updated
            }
            refreshMedia(synchronousLoad: false)
        }

        private func mediaKey(for wallpaper: Wallpaper, isDark: Bool) -> String {
            switch wallpaper {
            case let .image(representations, settings):
                let rid = largestImageRepresentation(representations)?.resource.id.stringRepresentation ?? ""
                return "img|\(rid)|\(settings.blur ? 1 : 0)"
            case let .file(slug, file, settings, isPattern, _):
                let intensity = isPattern && isDark ? (settings.intensity ?? 0) : 0
                return "file|\(slug)|\(file.fileId.id)|\(isPattern ? 1 : 0)|\(settings.blur ? 1 : 0)|\(isDark ? 1 : 0)|\(intensity)"
            default:
                return ""
            }
        }

        private func refreshMedia(synchronousLoad: Bool, force: Bool = false) {
            startMedia(for: state.wallpaper, synchronousLoad: synchronousLoad, force: force)
        }

        private func startMedia(for wallpaper: Wallpaper, synchronousLoad: Bool, force: Bool = false) {
            let isDark = currentPresentation.colors.isDark
            let key = mediaKey(for: wallpaper, isDark: isDark)
            if !force && key == loadedKey {
                return
            }
            loadedKey = key
            let maximumSize = WallpaperDimensions

            switch wallpaper {
            case .color, .gradient, .builtin, .none, .custom, .emoticon:
                loadedImage = nil
                imageDisposable.set(nil)
                statusDisposable.set(nil)
                mutate { s in
                    s.fetching = false
                    s.fetchProgress = 0
                    s.imageRevision += 1
                }
            case let .image(representations, settings):
                guard let largest = largestImageRepresentation(representations) else { return }
                let dimensions = largest.dimensions.size
                let boundingSize = dimensions.fitted(keepsImageAspect ? WallpaperPreviewImageBoundingSize : maximumSize)
                imageSize = dimensions
                let signal = chatWallpaper(
                    account: context.account,
                    representations: representations,
                    mode: .screen,
                    isPattern: false,
                    autoFetchFullSize: true,
                    scale: System.backingScale,
                    isBlurred: settings.blur,
                    synchronousLoad: synchronousLoad,
                    drawPatternOnly: true
                )
                loadImage(signal, palette: currentPresentation.colors, boundingSize: boundingSize, isPattern: false, intensity: settings.intensity)
                observeStatus(resource: largest.resource, synchronousLoad: synchronousLoad)
            case let .file(_, file, settings, isPattern, _):
                var representations: [TelegramMediaImageRepresentation] = []
                representations.append(contentsOf: file.previewRepresentations)
                if let dimensions = file.dimensions {
                    representations.append(TelegramMediaImageRepresentation(dimensions: dimensions, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                } else {
                    representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(maximumSize), resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                }
                guard let largest = largestImageRepresentation(representations) else { return }
                let dimensions = largest.dimensions.size
                let boundingSize = dimensions.aspectFilled(modalSize)
                imageSize = dimensions
                let signal = chatWallpaper(
                    account: context.account,
                    representations: representations,
                    file: file,
                    mode: .thumbnail,
                    isPattern: isPattern,
                    autoFetchFullSize: true,
                    scale: System.backingScale,
                    isBlurred: settings.blur,
                    synchronousLoad: synchronousLoad,
                    drawPatternOnly: true
                )
                loadImage(signal, palette: currentPresentation.colors, boundingSize: boundingSize, isPattern: isPattern, intensity: settings.intensity)
                observeStatus(resource: largest.resource, synchronousLoad: synchronousLoad)
            }
        }

        private func loadImage(_ signal: Signal<ImageDataTransformation, NoError>, palette: ColorPalette, boundingSize: NSSize, isPattern: Bool, intensity: Int32?) {
            let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: boundingSize, boundingSize: boundingSize, intrinsicInsets: NSEdgeInsets())
            let intense = CGFloat(abs(intensity ?? 0)) / 100.0
            let transformed: Signal<CGImage?, NoError> = signal
                |> mapToSignal { result in
                    Signal<ImageDataTransformation, NoError> { subscriber in
                        let prepared = {
                            subscriber.putNext(result)
                            subscriber.putCompletion()
                        }
                        if let prepare = result.prepare {
                            prepare(arguments, result.data, prepared)
                        } else {
                            prepared()
                        }
                        return EmptyDisposable
                    }
                    |> deliverOn(graphicsThreadPool)
                    |> map { result in
                        var image = result.execute(arguments, result.data)?.generateImage()
                        if palette.isDark, let img = image, isPattern {
                            image = generateImage(img.size, contextGenerator: { size, ctx in
                                ctx.clear(size.bounds)
                                ctx.setFillColor(NSColor.black.cgColor)
                                ctx.fill(size.bounds)
                                ctx.clip(to: size.bounds, mask: img)
                                ctx.clear(size.bounds)
                                ctx.setFillColor(NSColor.black.withAlphaComponent(1 - intense).cgColor)
                                ctx.fill(size.bounds)
                            })
                        }
                        return image
                    }
                }
                |> deliverOnMainQueue

            imageDisposable.set(transformed.start(next: { [weak self] image in
                guard let self, let image else { return }
                self.loadedImage = image
                self.mutate { s in
                    s.imageRevision += 1
                }
            }))
        }

        private func observeStatus(resource: MediaResource, synchronousLoad: Bool) {
            let signal = context.account.postbox.mediaBox.resourceStatus(resource, approximateSynchronousValue: synchronousLoad) |> deliverOnMainQueue
            statusDisposable.set(signal.start(next: { [weak self] status in
                guard let self else { return }
                switch status {
                case let .Fetching(_, progress), let .Paused(progress):
                    self.mutate { s in
                        s.fetching = true
                        s.fetchProgress = Double(progress)
                    }
                case .Local:
                    self.mutate { s in
                        s.fetching = false
                        s.fetchProgress = 1.0
                    }
                case .Remote:
                    break
                }
            }))
        }

        private var keepsImageAspect: Bool {
            if case .image = state.wallpaper {
                return source.keepsImageAspect
            }
            return false
        }

        private var croppedRect: NSRect {
            if keepsImageAspect {
                return imageSize.bounds
            }
            let fittedSize = WallpaperDimensions.aspectFitted(imageSize)
            return imageSize.bounds.focus(fittedSize)
        }

        private func applyWallpaper() {
            let current = state.wallpaper
            let bothPeer = state.forBoth
            let rect = croppedRect
            let context = self.context
            let source = self.source
            let onComplete = self.onComplete

            switch source {
            case .gallery, .link, .none:
                let signal = Self.cropWallpaperIfNeeded(current, account: context.account, rect: rect) |> mapToSignal { wallpaper in
                    moveWallpaperToCache(postbox: context.account.postbox, wallpaper: wallpaper)
                }
                _ = signal.start(next: { wallpaper in
                    _ = (updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { settings in
                        settings.updateWallpaper { $0.withUpdatedWallpaper(wallpaper) }.saveDefaultWallpaper().withSavedAssociatedTheme().withUpdatedBubbled(true)
                    }) |> deliverOnMainQueue).start(completed: {
                        var stats: [Signal<Void, NoError>] = []
                        switch source {
                        case let .gallery(wallpaper):
                            stats = [installWallpaper(account: context.account, wallpaper: wallpaper)]
                        case let .link(wallpaper):
                            stats = [installWallpaper(account: context.account, wallpaper: wallpaper), saveWallpaper(account: context.account, wallpaper: wallpaper)]
                        default:
                            break
                        }
                        _ = combineLatest(stats).start()
                        onComplete?(wallpaper.cloudWallpaper)
                    })
                })
            case .chat, .message:
                _ = (updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { settings in
                    settings.withUpdatedBubbled(true)
                }) |> deliverOnMainQueue).start(completed: {
                    let complete: Signal<Never, NoError>
                    switch current {
                    case let .image(representations, settings):
                        if let peerId = source.peerId {
                            let temporaryWallpaper: TelegramWallpaper = .image(representations, settings)
                            context.account.pendingPeerMediaUploadManager.add(peerId: peerId, content: .wallpaper(wallpaper: temporaryWallpaper, forBoth: bothPeer))
                        }
                        complete = .complete()
                    default:
                        switch source {
                        case let .chat(peer, _):
                            complete = context.engine.themes.setChatWallpaper(peerId: peer.id, wallpaper: current.cloudWallpaper, forBoth: bothPeer) |> `catch` { _ in .complete() }
                        case let .message(messageId, _):
                            complete = context.engine.themes.setExistingChatWallpaper(messageId: messageId, settings: current.settings, forBoth: bothPeer) |> `catch` { _ in .complete() } |> ignoreValues
                        default:
                            complete = .complete()
                        }
                    }
                    _ = complete.start()
                    onComplete?(current.cloudWallpaper)
                })
            case .custom:
                let signal = Self.cropWallpaperIfNeeded(current, account: context.account, rect: rect) |> mapToSignal { wallpaper in
                    moveWallpaperToCache(postbox: context.account.postbox, wallpaper: wallpaper)
                }
                _ = signal.start(next: { wallpaper in
                    onComplete?(wallpaper.cloudWallpaper)
                })
            }
        }

        var loadedPatternImage: CGImage? {
            loadedImage
        }

        var currentColors: [NSColor] {
            Self.extractColors(state.wallpaper)
        }

        func patternWallpaper(for id: String) -> Wallpaper? {
            patternById[id]
        }

        func buildPreviewEntries() -> [ChatHistoryEntry] {
            let fromUser1 = TelegramUser(id: PeerId(1), accessHash: nil, firstName: L.appearanceSettings.chatPreviewUserName1, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            let fromUser2 = TelegramUser(id: PeerId(2), accessHash: nil, firstName: L.appearanceSettings.chatPreviewUserName2, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

            let firstText: String
            let secondText: String
            switch initialWallpaper {
            case let .file(_, _, _, isPattern, _):
                if isPattern {
                    firstText = L.chat.wpColorFirstMessage
                    secondText = L.chat.wpColorSecondMessage
                } else {
                    firstText = L.chat.wpFirstMessage
                    secondText = L.chat.wpSecondMessage
                }
            case .image:
                firstText = L.chat.wpFirstMessage
                secondText = L.chat.wpSecondMessage
            default:
                firstText = L.chat.wpColorFirstMessage
                secondText = L.chat.wpColorSecondMessage
            }

            let peers = SimpleDictionary<PeerId, Peer>([fromUser2.id: fromUser2, fromUser1.id: fromUser1])
            let firstMessage = Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 0), globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 60 * 20 + 60 * 60 * 18, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser2, text: firstText, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let firstEntry: ChatHistoryEntry = .MessageEntry(firstMessage, MessageIndex(firstMessage), true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))

            let secondMessage = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 60 * 22 + 60 * 60 * 18, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser1, text: secondText, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let secondEntry: ChatHistoryEntry = .MessageEntry(secondMessage, MessageIndex(secondMessage), true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))

            var result: [ChatHistoryEntry] = [secondEntry, firstEntry]
            if case let .chat(peer, _) = source {
                let zeroMessage = Message(stableId: 111, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 0), globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 60 * 20 + 60 * 60 * 18, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser2, text: firstText, attributes: [], media: [TelegramMediaAction(action: .customText(text: L.wallpaper.backgroundNoApplyToPeer(peer.compactDisplayTitle), entities: [], additionalAttributes: nil))], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                let zeroEntry: ChatHistoryEntry = .MessageEntry(zeroMessage, MessageIndex(zeroMessage), true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))
                result.append(zeroEntry)
            }
            return result
        }

        private func measurePreviewHeight(width: CGFloat) -> CGFloat {
            guard let chatPreview else { return 0 }
            if previewRevision != state.themeRevision {
                chatPreview.update(entries: buildPreviewEntries(), presentation: currentPresentation)
                previewRevision = state.themeRevision
            }
            return chatPreview.height(width: width)
        }

        private func computeServiceColor(_ wallpaper: Wallpaper) -> NSColor {
            switch wallpaper {
            case .builtin:
                return getAverageColor(currentPresentation.colors.chatBackground)
            case let .color(color):
                return getAverageColor(NSColor(UInt32(color)))
            case let .gradient(_, colors, _):
                let nsColors = colors.map { NSColor(argb: $0) }
                if let first = nsColors.first {
                    let blended = nsColors.reduce(first) { $0.blended(withFraction: 0.5, of: $1) ?? $0 }
                    return getAverageColor(blended)
                }
                return getAverageColor(currentPresentation.colors.chatBackground)
            case .file(_, _, let settings, _, _):
                let nsColors = settings.colors.map { NSColor(argb: $0) }
                if let first = nsColors.first {
                    let blended = nsColors.reduce(first) { $0.blended(withFraction: 0.5, of: $1) ?? $0 }
                    return getAverageColor(blended)
                } else if let img = loadedImage {
                    return getAverageColor(NSImage(cgImage: img, size: img.size))
                }
                return getAverageColor(currentPresentation.colors.chatBackground)
            default:
                return getAverageColor(currentPresentation.colors.chatBackground)
            }
        }

        private func record(_ s: PreviewState) -> Value {
            let colors = Self.extractColors(s.wallpaper)
            let opaqueHexColors = colors.map { Self.rgbHex($0) }
            let selectedIndex = colors.isEmpty ? 0 : max(0, min(s.selectedColor, colors.count - 1))
            let selectedHex = colors.isEmpty ? "" : colors[selectedIndex].hexString.uppercased()
            let rotation = Int(Self.extractRotation(s.wallpaper) ?? 0)
            let colorsKey = colors.map { Self.argbHex($0) }.joined(separator: "-")

            let wallpaperKind: String
            let showBlur: Bool
            let showColor: Bool
            let showPattern: Bool
            let showRotate: Bool
            let hasPattern: Bool

            switch s.wallpaper {
            case .builtin:
                wallpaperKind = "builtin"
                showBlur = false
                showColor = false
                showPattern = false
                showRotate = false
                hasPattern = false
            case .color:
                wallpaperKind = "color"
                showBlur = false
                showColor = true
                showPattern = true
                showRotate = false
                hasPattern = false
            case .gradient:
                wallpaperKind = "gradient"
                showBlur = false
                showColor = true
                showPattern = true
                showRotate = true
                hasPattern = false
            case .image:
                wallpaperKind = "photo"
                showBlur = true
                showColor = false
                showPattern = false
                showRotate = false
                hasPattern = false
            case let .file(_, _, _, isPattern, _):
                wallpaperKind = isPattern ? "pattern" : "photo"
                showBlur = !isPattern
                showColor = isPattern
                showPattern = isPattern
                showRotate = isPattern
                hasPattern = isPattern
            default:
                wallpaperKind = "builtin"
                showBlur = false
                showColor = false
                showPattern = false
                showRotate = false
                hasPattern = false
            }

            let forBothTitle: String
            let requiresPremiumForBoth: Bool
            if case let .chat(peer, _) = source {
                forBothTitle = peer.isUser ? L.channel.wallpaperApplyBoth(peer.compactDisplayTitle) : ""
                requiresPremiumForBoth = !context.isPremium
            } else {
                forBothTitle = ""
                requiresPremiumForBoth = false
            }

            let closeAllOnApply: Bool
            if case .custom = source {
                closeAllOnApply = false
            } else {
                closeAllOnApply = true
            }

            let serviceColor = computeServiceColor(s.wallpaper)
            let serviceDarker = serviceColor.darker()
            let forBothDarker = currentPresentation.chatServiceItemColor.darker()

            let patternImage = loadedImage != nil ? "wpLoaded:\(s.imageRevision)" : ""
            let patternIntensity = Int(abs(s.wallpaper.settings.intensity ?? 50))

            var patternRecords: [Value] = [
                .record([
                    "id": .string("none"),
                    "isNone": .bool(true),
                    "selected": .bool(!hasPattern),
                    "thumb": .string(""),
                    "label": .string(L.chat.wpPatternNone),
                ])
            ]
            for (idx, pattern) in patterns.enumerated() {
                guard let pid = Self.patternId(pattern) else { continue }
                let isSelected = hasPattern && pattern.isSemanticallyEqual(to: s.wallpaper)
                patternRecords.append(.record([
                    "id": .string(pid),
                    "isNone": .bool(false),
                    "selected": .bool(isSelected),
                    "thumb": .string("wpPat:\(pid):\(colorsKey)"),
                    "label": .string(L.voiceOver.wallpaperPatternItem(idx + 1)),
                ]))
            }

            return .record([
                "ready": .bool(true),
                "wallpaperKind": .string(wallpaperKind),
                "colors": .list(opaqueHexColors.map(Value.string)),
                "selectedColor": .int(selectedIndex),
                "selectedHex": .string(selectedHex),
                "rotation": .int(rotation),
                "patternImage": .string(patternImage),
                "patternIntensity": .int(patternIntensity),
                "invert": .bool(currentPresentation.colors.isDark),
                "previewKey": .string("\(s.themeRevision)"),
                "showBlur": .bool(showBlur),
                "showColor": .bool(showColor),
                "showPattern": .bool(showPattern),
                "showRotate": .bool(showRotate),
                "isBlurred": .bool(s.wallpaper.isBlurred),
                "hasPattern": .bool(hasPattern),
                "isMultiColor": .bool(colors.count > 2),
                "canShare": .bool(canShare),
                "forBothTitle": .string(forBothTitle),
                "forBoth": .bool(s.forBoth),
                "requiresPremiumForBoth": .bool(requiresPremiumForBoth),
                "closeAllOnApply": .bool(closeAllOnApply),
                "fetching": .bool(s.fetching),
                "fetchProgress": .double(s.fetchProgress),
                "pillTint": .string(Self.rgbHex(serviceColor)),
                "pillTintAlpha": .double(Double(serviceColor.alphaComponent)),
                "pillTintSelected": .string(Self.rgbHex(serviceDarker)),
                "pillTintSelectedAlpha": .double(Double(serviceDarker.alphaComponent)),
                "forBothTintSelected": .string(Self.rgbHex(forBothDarker)),
                "forBothTintSelectedAlpha": .double(Double(forBothDarker.alphaComponent)),
                "patterns": .list(patternRecords),
                "intensity": .int(Int(s.intensity)),
                "themeRev": .int(s.themeRevision),
            ])
        }

        static func extractColors(_ wallpaper: Wallpaper) -> [NSColor] {
            switch wallpaper {
            case let .color(color):
                return [NSColor(argb: color)]
            case let .gradient(_, colors, _):
                return colors.map { NSColor(argb: $0) }
            case let .file(_, _, settings, _, _):
                return settings.colors.map { NSColor(argb: $0) }
            default:
                return []
            }
        }

        static func extractRotation(_ wallpaper: Wallpaper) -> Int32? {
            switch wallpaper {
            case let .gradient(_, _, rotation):
                return rotation
            case let .file(_, _, settings, _, _):
                return settings.rotation
            default:
                return nil
            }
        }

        static func isPatternWallpaper(_ wallpaper: Wallpaper) -> Bool {
            if case let .file(_, _, _, isPattern, _) = wallpaper {
                return isPattern
            }
            return false
        }

        static func patternId(_ wallpaper: Wallpaper) -> String? {
            if case let .file(_, file, _, _, _) = wallpaper, let id = file.id?.id {
                return String(id)
            }
            return nil
        }

        static func updatingColors(_ wallpaper: Wallpaper, colors: [NSColor], rotation: Int32?) -> Wallpaper {
            switch wallpaper {
            case let .file(_, _, settings, _, _):
                let updated = WallpaperSettings(
                    blur: settings.blur,
                    motion: settings.motion,
                    colors: colors.map { $0.argb },
                    intensity: settings.intensity,
                    rotation: rotation
                )
                return wallpaper.withUpdatedSettings(updated)
            default:
                if colors.count == 1, let first = colors.first {
                    return .color(first.argb)
                }
                return .gradient(nil, colors.map { $0.argb }, rotation)
            }
        }

        static func rgbHex(_ color: NSColor) -> String {
            let c = color.usingColorSpace(.sRGB) ?? color
            let r = Int(round(max(0, min(1, c.redComponent)) * 255))
            let g = Int(round(max(0, min(1, c.greenComponent)) * 255))
            let b = Int(round(max(0, min(1, c.blueComponent)) * 255))
            return String(format: "#%02x%02x%02x", r, g, b)
        }

        static func argbHex(_ color: NSColor) -> String {
            String(format: "%08x", color.argb)
        }

        static func shareWallpaper(_ context: any AccountContextProtocol, _ wallpaper: Wallpaper) {
            switch wallpaper {
            case let .file(slug, _, settings, isPattern, _):
                var options: [String] = []
                if settings.blur {
                    options.append("mode=blur")
                }
                if isPattern {
                    if !settings.colors.isEmpty {
                        let colors: [String] = settings.colors.map { value in
                            let color = NSColor(argb: value).rgbHexString.lowercased()
                            return String(color[color.index(after: color.startIndex) ..< color.endIndex])
                        }
                        options.append("bg_color=\(colors.joined(separator: "~"))")
                    }
                    if let intensity = settings.intensity {
                        options.append("intensity=\(intensity)")
                    } else {
                        options.append("intensity=50")
                    }
                    if let r = settings.rotation {
                        options.append("rotation=\(r)")
                    }
                }
                let optionsString = options.isEmpty ? "" : "?\(options.joined(separator: "&"))"
                AppActions.perform(.wallpaperShareLink, context, context.meUrlPrefix + "bg/\(slug)\(optionsString)")
            case let .color(color):
                var hex = NSColor(argb: color).rgbHexString.lowercased()
                hex = String(hex[hex.index(after: hex.startIndex) ..< hex.endIndex])
                AppActions.perform(.wallpaperShareLink, context, context.meUrlPrefix + "bg/\(hex)")
            case let .gradient(_, colors, r):
                let parts: [String] = colors.map { value in
                    let color = NSColor(argb: value).rgbHexString.lowercased()
                    return String(color[color.index(after: color.startIndex) ..< color.endIndex])
                }
                let rotation = r.map { "?rotation=\($0)" } ?? ""
                AppActions.perform(.wallpaperShareLink, context, context.meUrlPrefix + "bg/\(parts.joined(separator: "~"))" + rotation)
            default:
                break
            }
        }

        static func cropWallpaperImage(_ image: CGImage, dimensions: NSSize, rect: NSRect, magnify: CGFloat, settings: WallpaperSettings?, outputSize: NSSize) -> CGImage {
            let fittedSize = NSMakeSize(dimensions.width * magnify, dimensions.height * magnify)
            let cropped = generateImage(rect.size, contextGenerator: { size, ctx in
                ctx.clear(NSMakeRect(0, 0, size.width, size.height))
                ctx.interpolationQuality = .high
                ctx.setBlendMode(.normal)
                let imageRect = NSMakeRect(-rect.minX, -rect.minY, fittedSize.width, fittedSize.height)
                ctx.draw(image, in: imageRect)
            }, opaque: false, scale: 1.0)!

            let fitted = outputSize
            return generateImage(fitted, contextGenerator: { _, ctx in
                let imageRect = NSMakeRect(0, 0, fitted.width, fitted.height)
                ctx.clear(imageRect)
                if let settings = settings {
                    var patternTint = NSColor(rgb: 0xd6e2ee, alpha: 0.5)
                    var patternIntensity: CGFloat = 0.5
                    if let color = settings.colors.first {
                        if let intensity = settings.intensity {
                            patternIntensity = CGFloat(intensity) / 100.0
                        }
                        patternTint = NSColor(rgb: color, alpha: patternIntensity)
                    }
                    let color = patternTint.withAlphaComponent(1.0)
                    let intensity = patternTint.alpha

                    ctx.setBlendMode(.copy)
                    ctx.setFillColor(color.cgColor)
                    ctx.fill(imageRect)

                    ctx.setBlendMode(.normal)
                    ctx.interpolationQuality = .high
                    ctx.clip(to: imageRect, mask: cropped)
                    ctx.setFillColor(patternColor(for: color, intensity: intensity).cgColor)
                    ctx.fill(imageRect)
                } else {
                    ctx.draw(cropped, in: imageRect)
                }
            }, opaque: false, scale: 1.0)!
        }

        static func cropWallpaperIfNeeded(_ wallpaper: Wallpaper, account: Account, rect: NSRect, magnify: CGFloat = 1.0) -> Signal<Wallpaper, NoError> {
            Signal { subscriber in
                let disposable = MetaDisposable()
                switch wallpaper {
                case let .image(representations, _):
                    if let representation = largestImageRepresentation(representations) {
                        let path = account.postbox.mediaBox.resourceStoragePath(representation.resource)
                        if let image = MediaBoxContent.read(path: path).flatMap({ NSImage(isolatedData: $0, displayColorSpace: .displayP3) })?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                            let fittedDimensions = rect.size.fitted(NSMakeSize(customWallpaperMaxPixelSide, customWallpaperMaxPixelSide))
                            let fittedImage = cropWallpaperImage(image, dimensions: representation.dimensions.size, rect: rect, magnify: magnify, settings: nil, outputSize: fittedDimensions)
                            let options = NSMutableDictionary()
                            options.setValue(90 as NSNumber, forKey: kCGImageDestinationImageMaxPixelSize as String)
                            var result: [TelegramMediaImageRepresentation] = []
                            let colorQuality: Float = 0.1
                            options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                            let mutableData: CFMutableData = NSMutableData() as CFMutableData

                            if let colorDestination = CGImageDestinationCreateWithData(mutableData, kUTTypeJPEG, 1, nil) {
                                CGImageDestinationAddImage(colorDestination, fittedImage, options as CFDictionary)
                                if CGImageDestinationFinalize(colorDestination) {
                                    let thumbResource = LocalFileMediaResource(fileId: arc4random64())
                                    account.postbox.mediaBox.storeResourceData(thumbResource.id, data: mutableData as Data)
                                    result.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(fittedImage.backingSize.aspectFitted(NSMakeSize(90, 90))), resource: thumbResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                                }
                            }

                            disposable.set(putToTemp(image: NSImage(cgImage: fittedImage, size: fittedDimensions), compress: false).start(next: { path in
                                guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                                    subscriber.putCompletion()
                                    return
                                }
                                let resource = LocalFileMediaResource(fileId: arc4random64(), size: Int64(data.count))
                                account.postbox.mediaBox.storeResourceData(resource.id, data: data)
                                result.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(fittedDimensions), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                                subscriber.putNext(.image(result, settings: wallpaper.settings))
                                subscriber.putCompletion()
                            }))
                        }
                    }
                case let .file(slug, file, settings, isPattern, _):
                    let dimensions = file.dimensions?.size ?? WallpaperDimensions
                    if isPattern {
                        let path = account.postbox.mediaBox.cachedRepresentationStoragePath(file.resource.id, representation: CachedPatternWallpaperMaskRepresentation(size: nil))
                        if let image = MediaBoxContent.read(path: path).flatMap({ NSImage(isolatedData: $0, displayColorSpace: .displayP3) }) {
                            let size = image.size.aspectFilled(WallpaperDimensions)
                            let rendered = generateImage(size, contextGenerator: { size, ctx in
                                let imageRect = NSMakeRect(0, 0, size.width, size.height)
                                let colors: [NSColor]
                                var intensity: CGFloat = 0.5
                                if settings.colors.count == 1 {
                                    let combinedColor = NSColor(settings.colors.first!)
                                    intensity = combinedColor.alpha
                                    colors = [combinedColor.withAlphaComponent(1.0)]
                                } else if settings.colors.count > 1 {
                                    if let i = settings.intensity {
                                        intensity = CGFloat(i) / 100.0
                                    }
                                    colors = settings.colors.map { NSColor(argb: $0) }.reversed().map { $0.withAlphaComponent(1.0) }
                                } else {
                                    colors = [NSColor(rgb: 0xd6e2ee, alpha: 0.5)]
                                }

                                ctx.setBlendMode(.copy)
                                if colors.count == 1, let color = colors.first {
                                    ctx.setFillColor(color.cgColor)
                                    ctx.fill(imageRect)
                                } else if let gradient = CGGradient.evenlySpaced(colors) {
                                    ctx.saveGState()
                                    ctx.translateBy(x: imageRect.width / 2.0, y: imageRect.height / 2.0)
                                    ctx.rotate(by: CGFloat(settings.rotation ?? 0) * CGFloat.pi / -180.0)
                                    ctx.translateBy(x: -imageRect.width / 2.0, y: -imageRect.height / 2.0)
                                    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: imageRect.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                                    ctx.restoreGState()
                                }

                                ctx.setBlendMode(.normal)
                                ctx.interpolationQuality = .medium
                                if let cgMask = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                                    ctx.clip(to: imageRect, mask: cgMask)
                                }
                                if colors.count == 1, let color = colors.first {
                                    ctx.setFillColor(patternColor(for: color, intensity: intensity).cgColor)
                                    ctx.fill(imageRect)
                                } else if let gradient = CGGradient.evenlySpaced(colors.map { patternColor(for: $0, intensity: intensity).cgColor }) {
                                    ctx.translateBy(x: imageRect.width / 2.0, y: imageRect.height / 2.0)
                                    ctx.rotate(by: CGFloat(settings.rotation ?? 0) * CGFloat.pi / -180.0)
                                    ctx.translateBy(x: -imageRect.width / 2.0, y: -imageRect.height / 2.0)
                                    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: imageRect.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                                }
                            })!

                            disposable.set(putToTemp(image: NSImage(cgImage: rendered, size: size), compress: false).start(next: { path in
                                guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                                    subscriber.putCompletion()
                                    return
                                }
                                let resource = LocalFileMediaResource(fileId: arc4random64(), size: Int64(data.count))
                                account.postbox.mediaBox.storeResourceData(resource.id, data: data)
                                var attributes = file.attributes
                                for (i, attr) in attributes.enumerated() {
                                    if case .ImageSize = attr {
                                        attributes[i] = .ImageSize(size: PixelDimensions(size))
                                        break
                                    }
                                }
                                let updated: Wallpaper = .file(slug: slug, file: file.withUpdatedResource(resource).withUpdatedAttributes(attributes), settings: settings, isPattern: isPattern, gift: nil)
                                subscriber.putNext(updated)
                                subscriber.putCompletion()
                            }))
                        }
                        subscriber.putNext(wallpaper.withUpdatedSettings(settings))
                        subscriber.putCompletion()
                    } else if let path = account.postbox.mediaBox.completedResourceStoragePath(file.resource), let image = MediaBoxContent.read(path: path).flatMap({ NSImage(isolatedData: $0, displayColorSpace: .displayP3) })?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        let fittedImage = cropWallpaperImage(image, dimensions: dimensions, rect: rect, magnify: magnify, settings: nil, outputSize: WallpaperDimensions.aspectFitted(dimensions))
                        let options = NSMutableDictionary()
                        options.setValue(90 as NSNumber, forKey: kCGImageDestinationImageMaxPixelSize as String)
                        var result: [TelegramMediaImageRepresentation] = []
                        let colorQuality: Float = 0.1
                        options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                        let mutableData: CFMutableData = NSMutableData() as CFMutableData

                        if let colorDestination = CGImageDestinationCreateWithData(mutableData, kUTTypeJPEG, 1, nil) {
                            CGImageDestinationAddImage(colorDestination, fittedImage, options as CFDictionary)
                            if CGImageDestinationFinalize(colorDestination) {
                                let thumbResource = LocalFileMediaResource(fileId: arc4random64())
                                account.postbox.mediaBox.storeResourceData(thumbResource.id, data: mutableData as Data)
                                result.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(fittedImage.backingSize.aspectFitted(NSMakeSize(90, 90))), resource: thumbResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                            }
                        }

                        let fittedDimensions = WallpaperDimensions.aspectFitted(dimensions)
                        disposable.set(putToTemp(image: NSImage(cgImage: fittedImage, size: fittedDimensions), compress: false).start(next: { path in
                            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                                subscriber.putCompletion()
                                return
                            }
                            let resource = LocalFileMediaResource(fileId: arc4random64(), size: Int64(data.count))
                            account.postbox.mediaBox.storeResourceData(resource.id, data: data)
                            result.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(fittedDimensions), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))

                            var attributes = file.attributes
                            for (i, attr) in attributes.enumerated() {
                                if case .ImageSize = attr {
                                    attributes[i] = .ImageSize(size: PixelDimensions(fittedDimensions))
                                    break
                                }
                            }

                            let updated: Wallpaper = .file(slug: slug, file: file.withUpdatedPreviewRepresentations(result).withUpdatedResource(resource).withUpdatedAttributes(attributes), settings: settings, isPattern: isPattern, gift: nil)
                            subscriber.putNext(updated)
                            subscriber.putCompletion()
                        }))
                    } else {
                        subscriber.putNext(wallpaper)
                        subscriber.putCompletion()
                    }
                default:
                    subscriber.putNext(wallpaper)
                    subscriber.putCompletion()
                }
                return ActionDisposable {
                    disposable.dispose()
                }
            } |> runOn(resourcesQueue)
        }
    }

    private final class WallpaperPreviewImageSource: LoomImageSource {
        private weak var session: Session?

        init(session: Session) {
            self.session = session
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix("wpLoaded:") || name.hasPrefix("wpCheck:") || name.hasPrefix("wpIcon:") || name.hasPrefix("wpPat:")
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            let effectiveScale = max(1, scale)
            if name.hasPrefix("wpLoaded:") {
                update(session?.loadedPatternImage, false)
                return nil
            }
            if name.hasPrefix("wpCheck:") {
                let checked = name.hasSuffix(":1")
                update(Self.drawCheckbox(checked: checked, scale: effectiveScale), false)
                return nil
            }
            if name.hasPrefix("wpIcon:") {
                let parts = name.split(separator: ":")
                let kind = parts.count > 1 ? String(parts[1]) : ""
                let image: CGImage?
                switch kind {
                case "share":
                    image = TelegramThemeHooks.shared.image(.iconShareStickerPack).precomposed(theme.colors.text)
                case "play":
                    image = theme.icons.wallpaper_color_play
                case "rotate":
                    image = theme.icons.wallpaper_color_rotate
                default:
                    image = nil
                }
                update(image, false)
                return nil
            }
            if name.hasPrefix("wpPat:"), let session {
                let parts = name.split(separator: ":")
                let id = parts.count > 1 ? String(parts[1]) : ""
                guard let pattern = session.patternWallpaper(for: id), case let .file(_, file, _, _, _) = pattern else {
                    update(nil, false)
                    return nil
                }
                let colors = session.currentColors
                let emptyColor: TransformImageEmptyColor
                if colors.count > 1 {
                    let resolved = colors.map { $0.withAlphaComponent($0.alpha == 0 ? 0.5 : $0.alpha) }
                    emptyColor = .gradient(colors: resolved, intensity: resolved.first?.alpha ?? 0.5, rotation: nil)
                } else if let color = colors.first {
                    emptyColor = .color(color)
                } else {
                    emptyColor = .color(NSColor(rgb: 0xd6e2ee, alpha: 0.5))
                }
                let bounding = size.width > 0 && size.height > 0 ? size : NSMakeSize(80, 80)
                let arguments = TransformImageArguments(
                    corners: ImageCorners(radius: 12),
                    imageSize: pattern.dimensions.aspectFilled(NSMakeSize(300, 300)),
                    boundingSize: bounding,
                    intrinsicInsets: NSEdgeInsets(),
                    emptyColor: emptyColor
                )
                var representations: [TelegramMediaImageRepresentation] = []
                if let dimensions = file.dimensions {
                    representations.append(TelegramMediaImageRepresentation(dimensions: dimensions, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                } else {
                    representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 300, height: 300), resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                }

                let account = session.context.account
                let disposable = MetaDisposable()
                let cacheSignal = cachedMedia(media: file, arguments: arguments, scale: effectiveScale) |> deliverOnMainQueue
                let fetchSignal = chatWallpaper(
                    account: account,
                    representations: representations,
                    file: file,
                    mode: .thumbnail,
                    isPattern: true,
                    autoFetchFullSize: true,
                    scale: effectiveScale,
                    isBlurred: false,
                    synchronousLoad: false,
                    drawPatternOnly: false
                )

                var deliveredFull = false
                let cacheDisp = cacheSignal.start(next: { cached in
                    if let img = cached?.image {
                        update(img, false)
                    }
                    if cached?.highQuality == true {
                        deliveredFull = true
                    }
                })
                cacheDisp.dispose()

                if !deliveredFull {
                    let transformed: Signal<CGImage?, NoError> = fetchSignal
                        |> mapToSignal { result in
                            Signal<ImageDataTransformation, NoError> { subscriber in
                                let ready = {
                                    subscriber.putNext(result)
                                    subscriber.putCompletion()
                                }
                                if let prepare = result.prepare {
                                    prepare(arguments, result.data, ready)
                                } else {
                                    ready()
                                }
                                return EmptyDisposable
                            }
                            |> deliverOn(graphicsThreadPool)
                            |> map { result in
                                guard let context = result.execute(arguments, result.data), let image = context.generateImage() else {
                                    return nil
                                }
                                cacheMedia(TransformImageResult(image, context.isHighQuality), media: file, arguments: arguments, scale: System.backingScale)
                                return image
                            }
                        }
                        |> deliverOnMainQueue
                    disposable.set(transformed.start(next: { img in
                        if let img {
                            update(img, true)
                        }
                    }))
                    return LoomImageRequest { disposable.dispose() }
                }
                return nil
            }
            update(nil, false)
            return nil
        }

        private static func makeFlippedContext(size: CGSize, scale: CGFloat, draw: (CGContext, CGRect) -> Void) -> CGImage? {
            let pw = Int(round(size.width * scale))
            let ph = Int(round(size.height * scale))
            guard pw > 0, ph > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
                return nil
            }
            ctx.translateBy(x: 0, y: CGFloat(ph))
            ctx.scaleBy(x: scale, y: -scale)
            draw(ctx, CGRect(origin: .zero, size: size))
            return ctx.makeImage()
        }

        private static func drawCheckbox(checked: Bool, scale: CGFloat) -> CGImage? {
            let size = CGSize(width: 16, height: 16)
            return makeFlippedContext(size: size, scale: scale) { ctx, bounds in
                ctx.round(bounds.size, bounds.height / 2)
                let borderWidth: CGFloat = 2.0
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(borderWidth)
                ctx.strokeEllipse(in: bounds.insetBy(dx: borderWidth / 2.0, dy: borderWidth / 2.0))
                if checked {
                    ctx.setFillColor(NSColor.white.cgColor)
                    ctx.fillEllipse(in: bounds)
                    let center = CGPoint(x: bounds.width / 2.0, y: bounds.height / 2.0)
                    let s = CGPoint(x: center.x - 4.0, y: center.y + 1.0)
                    let p1 = CGPoint(x: 3.0, y: 3.0)
                    let p2 = CGPoint(x: 5.0, y: -6.0)
                    ctx.move(to: CGPoint(x: s.x + p1.x + p2.x, y: s.y + p1.y + p2.y))
                    ctx.addLine(to: CGPoint(x: s.x + p1.x, y: s.y + p1.y))
                    ctx.addLine(to: s)
                    ctx.setBlendMode(.clear)
                    ctx.setLineWidth(borderWidth)
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)
                    ctx.setMiterLimit(10.0)
                    ctx.strokePath()
                }
            }
        }
    }
}

private let WallpaperPreviewImageBoundingSize = NSMakeSize(max(WallpaperDimensions.width, WallpaperDimensions.height), max(WallpaperDimensions.width, WallpaperDimensions.height))
