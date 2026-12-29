import Foundation
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import PlatformServices; import FoundationUtils; import Colors

final class QuickPreviewImageLayer: LoomSlotArtwork {
    private let image = LoomImageLoad()
    private var load: (LoomImageLoad, CGSize, CGFloat) -> Void
    private var renderedSize: CGSize?
    private var renderedScale: CGFloat?

    init(load: @escaping (LoomImageLoad, CGSize, CGFloat) -> Void) {
        self.load = load
        super.init(image.layer, playsMedia: false)
    }

    func replace(with next: QuickPreviewImageLayer) {
        load = next.load
        renderedSize = nil
    }

    override func hostChanged() {
        image.didDisplay = { [weak host = host] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
    }

    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != renderedSize || scale != renderedScale else { return }
        renderedSize = size
        renderedScale = scale
        load(image, size, scale)
    }
}

final class QuickPreviewVideoLayer: LoomSlotArtwork {
    private let surface = MediaPlayerSurface()
    private let player: MediaPlayer

    init(player: MediaPlayer) {
        self.player = player
        super.init(surface.layer, playsMedia: false)
        player.actionAtEnd = .loop(nil)
        player.attachPlayerSurface(surface)
        player.play()
    }

    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        surface.bounds = CGRect(origin: .zero, size: size)
    }
}

public enum QuickPreviewPlayback {
    public static func present(_ source: QuickPreviewSource, window: PlatformWindow, context: any AccountContextProtocol, initial seed: QuickPreviewTarget? = nil, tracksPress: Bool = true) -> Bool {
        guard window.isKeyWindow, let window = window as? HandlerWindow,
              let initial = seed ?? source.previewTarget(atWindowPoint: window.pointerLocation) else { return false }
        let size = CGSize(width: min(context.window.frame.width - 50, 500), height: min(context.window.frame.height - 50, 500))
        let session = tracksPress ? Gesture(window: window, targetAtPointer: { [weak window] in
            guard let window else { return nil }
            return source.previewTarget(atWindowPoint: window.pointerLocation)
        }) : nil
        let preview = PreviewSession(context: context, media: initial.media)
        guard let screen = LoomScreens.controller("media.stickerpreview", context: context,
            state: ["preview": preview.descriptor, "width": .double(size.width), "height": .double(size.height)],
            native: ["session": preview], onResult: { result in
            session?.finish(scaleToTarget: result.isTruthy)
        }) as? LoomScreenController else { return false }

        let modal = LoomScreenModal(screen, size: size)
        session?.modal = modal
        screen.onEvent = { [weak session, weak screen] event, args in
            switch event {
            case "display":
                guard args.count == 3, let revision = args[0].asInt, let picture = args[1].asString else { return }
                preview.display(revision: revision, picture: picture, effect: args[2].asString)
            case "track":
                session?.track(preview: preview) { [weak screen] name, values in screen?.handle(name, values) }
            case "stopTracking": session?.stop()
            default: break
            }
        }
        let style: LoomModalStyle
        if let anchor = initial.anchor, let content = window.contentHost {
            style = .scale(from: scaleSource(of: anchor, in: content))
        } else {
            style = .sheet
        }
        LoomModals.controllers(in: window).reversed().lazy.compactMap { $0 as? LoomScreenModal }.first { $0.screen.screenId == screen.screenId }?.close()
        let responder = window.focusTarget
        LoomScreens.present(modal, for: window, style: style)
        if tracksPress, let presentation = modal.modal { window.removeAllHandlers(for: presentation) }
        if window.focusTarget !== responder { window.makeFirstResponder(responder) }
        return true
    }

    static func scaleSource(of anchor: QuickPreviewAnchor, in content: PlatformHost) -> CGRect {
        var rect = anchor.rect(in: content)
        if !content.isFlipped { rect.origin.y = content.bounds.height - rect.maxY }
        return rect
    }

    private final class Gesture {
        private weak var preview: PreviewSession?
        weak var modal: LoomScreenModal?
        private weak var window: HandlerWindow?
        private let targetAtPointer: () -> QuickPreviewTarget?
        private var releaseRect: CGRect?

        init(window: HandlerWindow, targetAtPointer: @escaping () -> QuickPreviewTarget?) {
            self.window = window
            self.targetAtPointer = targetAtPointer
        }

        deinit { stop() }

        private var tracking = false

        func track(preview: PreviewSession, send: @escaping (String, [Value]) -> Void) {
            guard !tracking, let window else { return }
            tracking = true
            self.preview = preview
            window.set(.mouseDragged, with: self, priority: .supreme) { [weak self, weak preview] _ in
                guard let self, let preview else { return .rejected }
                let next = self.targetAtPointer().map { preview.select($0.media) } ?? .null
                send("previewDragged", [next])
                return .invoked
            }

            window.set(.mouseUp, with: self, priority: .supreme) { [weak self] _ in
                guard let self else { return .rejected }
                self.stop()
                if let anchor = self.targetAtPointer()?.anchor,
                   let background = self.modal?.modal?.containerView.superview {
                    self.releaseRect = anchor.rect(in: background)
                }
                send("previewReleased", [.bool(self.releaseRect != nil)])
                return .invoked
            }
        }

        func stop() { window?.removeAllHandlers(for: self) }

        func finish(scaleToTarget: Bool) {
            guard scaleToTarget, let releaseRect, let modal, let root = modal.screen.loomView,
                  let name = preview?.activeArtwork, let artwork = root.element(id: name) else {
                modal?.close()
                return
            }
            if let artworkLayer = preview?.artwork(named: name)?.layer ?? root.attachmentLayer(id: name), artworkLayer.superlayer != nil, !artworkLayer.bounds.isEmpty {
                modal.close(animationType: .scaleLayerToRect(releaseRect, artworkLayer, root, root.rect(of: artwork)))
            } else {
                modal.close()
            }
        }
    }

    private final class PreviewSession: LoomScreenLibrary {
        private let context: any AccountContextProtocol
        private var media: QuickPreviewMedia
        private var revision = 0
        private var displayedRevision: Int?
        private var picture: (name: String, layer: LoomHostedLayer)?
        private var frames: StickerPreviewFrames?
        private(set) var activeArtwork: String?
        private(set) lazy var descriptor = makeDescriptor()

        init(context: any AccountContextProtocol, media: QuickPreviewMedia) {
            self.context = context
            self.media = media
        }

        func bind(_ screen: inout LoomScreenConfiguration) {
            screen.environment = screen.environment.map { base in
                base.derived {
                    var context = base.refreshTheme()
                    context.theme.nativeFonts["quickPreviewCaption"] = .normal(30)
                    return context
                }
            }
            screen.layers = { [weak self] in self?.artwork(named: $0.style.image) }
        }

        func artwork(named name: String) -> LoomHostedLayer? {
            return picture?.name == name ? picture?.layer : nil
        }

        func select(_ media: QuickPreviewMedia) -> Value {
            if self.media != media {
                self.media = media
                revision += 1
                descriptor = makeDescriptor()
            }
            return descriptor
        }

        func display(revision: Int, picture name: String, effect effectName: String?) {
            guard revision == self.revision, displayedRevision != revision else { return }
            if let artwork = QuickPreviewPlayback.artwork(media, context: context) {
                if let current = self.picture, current.name == name,
                   let reused = current.layer as? QuickPreviewImageLayer, let next = artwork as? QuickPreviewImageLayer {
                    reused.replace(with: next)
                } else {
                    picture = (name, artwork)
                }
            } else {
                picture = nil
            }
            activeArtwork = name
            displayedRevision = revision
        }

        private func makeDescriptor() -> Value {
            let file = media.fileReference?.media
            frames = media.kind == .animatedSticker ? file.map { StickerPreviewFrames($0, context: context) } : nil
            let image = media.imageReference?.media
            let dimensions = file?.dimensions?.size ?? image.flatMap { largestImageRepresentation($0.representations)?.dimensions.size }
            return .record([
                "revision": .int(revision),
                "kind": .string(media.kind.rawValue),
                "frames": frames?.sticker.map(Value.string) ?? .null,
                "effectFrames": frames?.effect.map(Value.string) ?? .null,
                "dimensions": StickerPremiumPreview.dimensionsRecord(dimensions),
                "stickerText": file?.stickerText.map(Value.string) ?? .null,
                "emojiText": file?.customEmojiText.map(Value.string) ?? .null,
                "customEmoji": .bool(file?.isCustomEmoji ?? false),
                "premiumEffect": .bool(file?.premiumEffect != nil),
            ])
        }
    }

    static func artwork(_ media: QuickPreviewMedia, context: any AccountContextProtocol) -> LoomHostedLayer? {
        switch media {
        case let .file(reference, .sticker):
            return QuickPreviewImageLayer { image, size, scale in
                let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
                image.display(chatMessageSticker(engine: context.engine, file: reference, small: false, scale: scale, fetched: true), arguments: arguments, animate: true)
            }
        case let .image(reference):
            return QuickPreviewImageLayer { image, size, scale in
                let arguments = TransformImageArguments(corners: LoomImageOptions(radius: .cornerRadius), imageSize: size, boundingSize: size, resizeMode: .none)
                image.display(chatMessagePhoto(account: context.account, imageReference: reference, scale: scale, synchronousLoad: true), arguments: arguments, cached: cachedMedia(media: reference.media, arguments: arguments, scale: scale, positionFlags: nil), clear: false, animate: false)
            }
        case let .file(reference, .video):
            let player = MediaPlayer(engine: context.engine, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(reference.media.resource), streamable: reference.media.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: true, volume: 1, fetchAutomatically: true)
            return QuickPreviewVideoLayer(player: player)
        case let .file(reference, .gif):
            return GifPreviewPlaybackLayer(account: context.account, reference: reference)
        case .file(_, .animatedSticker), .file(_, .image):
            return nil
        }
    }
}

final class StickerPreviewFrames {
    private let file: EmojiFrameRegistration?
    private let animation: FrameSourceRegistration?

    private var request: EmojiFirstFrameRequest?
    private var revision = 0
    var sticker: String? { source(still: false) }
    func source(still: Bool) -> String? { file.map { $0.source(.loop, still: still) + ($0.tintable ? ":tint" : "") } }

    func sample(_ name: String, revision: Int, screen: LoomScreenController?) {
        guard revision > 0, self.revision != revision, let screen, let file else { return }
        self.revision = revision
        request = EmojiFrames.firstFrame(key: file.key, size: CGSize(width: 60, height: 60)) { [weak self, weak screen] image in
            guard let image, let sample = stickerEditBadgeSample(PlatformImage(image)) else { return }
            DispatchQueue.main.async {
                guard self?.revision == revision else { return }
                screen?.handle("editBadgeSample", [.string(name), .int(revision), sample])
            }
        }
    }

    var effect: String? { animation.map { "frames:\($0.key):loop:keep" } }

    init(_ sticker: TelegramMediaFile, context: any AccountContextProtocol) {
        file = EmojiFrames.register(file: sticker, context: context)
        animation = sticker.premiumEffect.flatMap { thumbnail in
            let descriptor = FrameSourceDescriptor(contentId: "sticker-effect/\(sticker.fileId.id)")
            return FrameSource.shared?.register(descriptor) { [engine = context.engine] deliver in
                let group = DisposableSet()
                let reference = sticker.packFileReference
                group.add(engine.resources.fetch(reference: reference.stickerResourceReference(thumbnail.resource),
                                                  userLocation: reference.userLocation, userContentType: reference.userContentType).start())
                group.add((engine.resources.data(resource: EngineMediaResource(thumbnail.resource))
                    |> filter(\.isComplete) |> take(1) |> deliverOn(resourcesQueue)).start(next: { resource in
                        deliver(resource.read().map { FrameSourceLoaded(data: $0) })
                    }))
                return group.dispose
            }
        }
    }
}
