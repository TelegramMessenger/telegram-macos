import Foundation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import PlatformServices; import FoundationUtils; import Colors

final class QuickPreviewImageLayer: LoomHostedArtwork {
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

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != renderedSize || scale != renderedScale else { return }
        renderedSize = size
        renderedScale = scale
        load(image, size, scale)
    }
}

final class QuickPreviewVideoLayer: LoomHostedArtwork {
    private let surface = MediaPlayerSurface()
    private let player: MediaPlayer

    init(player: MediaPlayer) {
        self.player = player
        super.init(surface.layer, playsMedia: false)
        player.actionAtEnd = .loop(nil)
        player.attachPlayerSurface(surface)
        player.play()
    }

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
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
            if let artworkLayer = preview?.artwork(named: name)?.layer, artworkLayer.superlayer != nil, !artworkLayer.bounds.isEmpty {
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
        private var effect: (name: String, layer: QuickPreviewAnimationLayer)?
        var activeArtwork: String? { picture?.name }
        private(set) lazy var descriptor = Self.descriptor(for: media, revision: revision)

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
            if let effect, effect.name == name { return effect.layer }
            return picture?.name == name ? picture?.layer : nil
        }

        func select(_ media: QuickPreviewMedia) -> Value {
            if self.media != media {
                self.media = media
                revision += 1
                descriptor = Self.descriptor(for: media, revision: revision)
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
            if let effectName, let file = media.fileReference?.media, let load = QuickPreviewPlayback.effectSource(file, context: context) {
                if let effect, effect.name == effectName {
                    effect.layer.replaceSource(with: load)
                } else {
                    effect = (effectName, QuickPreviewAnimationLayer(load: load))
                }
            } else {
                effect = nil
            }
            displayedRevision = revision
        }

        private static func descriptor(for media: QuickPreviewMedia, revision: Int) -> Value {
            let file = media.fileReference?.media
            let image = media.imageReference?.media
            let dimensions = file?.dimensions?.size ?? image.flatMap { largestImageRepresentation($0.representations)?.dimensions.size }
            return .record([
                "revision": .int(revision),
                "kind": .string(media.kind.rawValue),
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
                image.display(chatMessageSticker(postbox: context.account.postbox, file: reference, small: false, scale: scale, fetched: true), arguments: arguments, animate: true)
            }
        case let .image(reference):
            return QuickPreviewImageLayer { image, size, scale in
                let arguments = TransformImageArguments(corners: LoomImageOptions(radius: .cornerRadius), imageSize: size, boundingSize: size, resizeMode: .none)
                image.display(chatMessagePhoto(account: context.account, imageReference: reference, scale: scale, synchronousLoad: true), arguments: arguments, cached: cachedMedia(media: reference.media, arguments: arguments, scale: scale, positionFlags: nil), clear: false, animate: false)
            }
        case let .file(reference, .video):
            let player = MediaPlayer(postbox: context.account.postbox, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(reference.media.resource), streamable: reference.media.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: true, volume: 1, fetchAutomatically: true)
            return QuickPreviewVideoLayer(player: player)
        case let .file(reference, .gif):
            return GifPreviewPlaybackLayer(account: context.account, reference: reference)
        case let .file(reference, .animatedSticker):
            return QuickPreviewAnimationLayer(load: animationSource(reference, context: context))
        case .file(_, .image):
            return nil
        }
    }

    private static func animationSource(_ reference: FileMediaReference, context: any AccountContextProtocol) -> QuickPreviewAnimationLayer.Load {
        let file = reference.media
        let data: Signal<MediaResourceData, NoError>
        if let resource = file.resource as? LocalBundleResource {
            data = LocalBundleResources.data(name: resource.name, ext: resource.ext)
        } else {
            data = context.account.postbox.mediaBox.resourceData(file.resource, attemptSynchronously: true)
        }
        return { size, scale, textColor in
            data |> map { resourceData -> LottieAnimation? in
                guard resourceData.complete, let bytes = resourceData.read() else { return nil }
                let format: LottieAnimationType = file.isWebm ? .webm : file.mimeType == "image/webp" ? .webp : .lottie
                guard let source = file.isWebm ? resourceData.storagePath.data(using: .utf8) : bytes else { return nil }
                let colors: [LottieColor] = file.isCustomTemplateEmoji ? [.init(keyPath: "", color: textColor)] : []
                return LottieAnimation(compressed: source, key: .init(key: .media(file.id), size: size, backingScale: scale), type: format, cachePurpose: .none, colors: colors)
            }
        }
    }

    static func effectSource(_ file: TelegramMediaFile, context: any AccountContextProtocol) -> QuickPreviewAnimationLayer.Load? {
        guard let effect = file.premiumEffect else { return nil }
        let data = context.account.postbox.mediaBox.resourceData(effect.resource) |> filter { $0.complete } |> take(1)
        return { size, scale, _ in
            let key = LottieAnimationEntryKey(key: .bundle("_premium_\(file.fileId)"), size: size, backingScale: scale)
            return data |> map { resource in
                resource.read().map { LottieAnimation(compressed: $0, key: key, cachePurpose: .none, playPolicy: .loop) }
            }
        }
    }
}

final class QuickPreviewAnimationLayer: LoomHostedArtwork {
    typealias Load = (CGSize, Int, PlatformColor) -> Signal<LottieAnimation?, NoError>

    private let subscription = MetaDisposable()
    private var source: Load
    private var size: CGSize = .zero
    private var scale = 0
    private var textColor: PlatformColor?
    private var animation: LottieAnimation?
    private var player: AnimationPlayerContext?
    private var generation = 0

    init(load: @escaping Load) {
        self.source = load
        super.init(playsMedia: false)
        layer.contentsGravity = .resize
    }

    deinit { subscription.dispose() }

    func replaceSource(with load: @escaping Load) {
        source = load
        size = .zero
    }

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        let scale = scale.animationScale
        let tint = PlatformColor(theme.color(nil, default: "text"))
        guard size.width > 0, size.height > 0, size != self.size || scale != self.scale || tint != self.textColor else { return }
        self.size = size
        self.scale = scale
        self.textColor = tint
        let signal = source(size, scale, tint) |> deliverOnMainQueue
        subscription.set(signal.start(next: { [weak self] animation in self?.play(animation) }))
    }

    private func play(_ animation: LottieAnimation?) {
        guard self.animation != animation else { return }
        let preserveFrame = self.animation?.backingScale != animation?.backingScale && animation != nil
        self.animation = animation
        generation += 1
        let generation = self.generation
        var hasFrame = false
        player = animation.map { animation in
            AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
                let image = frame.image
                lottieDispatchMain {
                    guard let self, self.generation == generation, let image else { return }
                    self.layer.contents = image
                    hasFrame = true
                }
            }, release: {}, updateState: { [weak self] state in
                switch state {
                case .failed, .stoped:
                    lottieDispatchMain {
                        guard let self, self.generation == generation, !hasFrame else { return }
                        self.layer.contents = nil
                    }
                default:
                    break
                }
            })
        }
        if !preserveFrame, layer.contents != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.032) { [weak self] in
                guard let self, self.generation == generation, !hasFrame else { return }
                self.layer.contents = nil
            }
        }
    }
}
