import ChatModeTypes
import Foundation
import LocalAnimations
import PlatformServices
import FoundationUtils
import LoomCore
import LoomUI
import InputDataUI
import TelegramCore
import SwiftSignalKit
import LottiePlayer
import TelegramContext
import TelegramUtils
import TelegramTheme

public final class CustomReactionEffect {
    public enum Style {
        case particles
        case inlinePattern(mirrored: Bool)
    }

    public var triggerOnFinish: () -> Void = {}

    public var view: any LoomPageView { screen.platformView }

    private var screen: LoomEmbeddedScreen!
    private let context: any AccountContextProtocol
    private let disposable = MetaDisposable()
    private var artwork: (frames: FrameSourceRegistration, animation: LottieAnimation)?
    private let strike = ParticleStage()
    private var file: TelegramMediaFile?
    private var patternSticker: EmojiFrameRegistration?
    private var finished = false
    private var leaving: CustomReactionEffect?
    private var zoomToken = 0
    private var zoomCompletion: ((Bool) -> Void)?

    public convenience init?(frame: CGRect, context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile? = nil, style: Style = .particles) {
        self.init(frame: frame, context: context, reaction: CustomReactionEffect.reaction(style), box: nil)
        load(fileId: fileId, size: CGSize(width: floor(frame.width / 2), height: floor(frame.height / 2)), style: style)
    }

    convenience init?(frame: CGRect, context: any AccountContextProtocol, animation: LottieAnimation, box: CGRect) {
        self.init(frame: frame, context: context, reaction: CustomReactionEffect.lottieReaction, box: box)
        setAnimation(animation)
    }

    private init?(frame: CGRect, context: any AccountContextProtocol, reaction: Value, box: CGRect?) {
        self.context = context
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        var state: [String: Value] = ["reaction": reaction]
        if let box {
            state["box"] = CustomReactionEffect.box(box)
        }
        guard let screen = LoomEmbeddedScreen(
            CustomReactionEffect.source,
            environment: environment,
            account: context as AnyObject,
            frame: frame,
            state: state,
            layers: { [weak self] element in
                self?.hostedLayer(element)
            },
            prefetchImages: false
        ) else {
            return nil
        }
        self.screen = screen
        view.passesThroughNonInteractive = true
        view.setAccessibilityElement(false)
        screen.onEvent = { [weak self] name, value in
            switch name {
            case "finished":
                self?.finish()
            case "artworkFinished":
                self?.artwork?.animation.triggerOn?.1()
            case "left":
                self?.leave(animated: false)
            case "zoomed":
                self?.zoomed(value.first?.asInt)
            default:
                break
            }
        }
        view.onWindowWillChange = { [self] window in
            if window == nil {
                self.release()
            }
        }
        strike.onFinish = { [weak self] in
            self?.finish()
        }
    }

    deinit {
        disposable.dispose()
    }

    static let source: LoomScreenSource = .bundled(id: "scene.reaction.effect", bundle: .module)

    static let lottieReaction: Value = .record(["kind": .string("lottie"), "mirrored": .bool(false), "duration": .double(0), "copies": .list([])])

    static func reaction(_ style: Style) -> Value {
        switch style {
        case .particles:
            return .record(["kind": .string("particles"), "mirrored": .bool(false), "duration": .double(0), "copies": .list([])])
        case let .inlinePattern(mirrored):
            return .record(["kind": .string("pattern"), "mirrored": .bool(mirrored), "duration": .double(ReactionBurstPattern.duration), "copies": .list(burstCopies())])
        }
    }

    static func box(_ rect: CGRect) -> Value {
        return .record(["x": .double(Double(rect.minX)), "y": .double(Double(rect.minY)), "width": .double(Double(rect.width)), "height": .double(Double(rect.height))])
    }

    func place(_ rect: CGRect) {
        screen.handle("place", [.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
    }

    func zoom(from: CGFloat, to: CGFloat, duration: Double, spring: Bool, completion: ((Bool) -> Void)?) {
        let previous = zoomCompletion
        zoomToken += 1
        zoomCompletion = completion
        previous?(false)
        screen.handle("zoom", [.double(Double(from)), .double(Double(to)), .double(duration), .bool(spring), .double(PlatformClock.now), .int(zoomToken)])
    }

    public func leave(animated: Bool) {
        leaving = animated ? self : nil
        if animated { screen.handle("leave") } else { view.removeFromSuperview() }
    }

    private func zoomed(_ token: Int?) {
        guard token == zoomToken, let completion = zoomCompletion else {
            return
        }
        zoomCompletion = nil
        completion(true)
    }

    private static func burstCopies() -> [Value] {
        ReactionBurstPattern.tracks.enumerated().map { copy, samples in
            return .record([
                "id": .string("copy-\(copy)"),
                "x": .list(samples.map { .double(Double($0.position.x)) }),
                "y": .list(samples.map { .double(Double($0.position.y)) }),
                "sx": .list(samples.map { .double(Double($0.scale.width)) }),
                "sy": .list(samples.map { .double(Double($0.scale.height)) }),
                "opacity": .list(samples.map { .double(Double($0.opacity)) }),
            ])
        }
    }

    private func load(fileId: Int64, size: CGSize, style: Style) {
        let context = self.context
        let signal: Signal<LottieAnimation?, NoError> = context.engine.stickers.loadedStickerPack(reference: .emojiGenericAnimations, forceActualized: false) |> map { pack -> StickerPackItem? in
            switch pack {
            case let .result(_, items, _):
                for item in items {
                    _ = context.engine.resources.fetch(reference: .standalone(resource: item.file._parse().resource), userLocation: .other, userContentType: .init(file: item.file._parse())).start()
                }
                return items.randomElement()
            default:
                return nil
            }
        } |> mapToSignal { item -> Signal<Data?, NoError> in
            if let item = item {
                return context.engine.resources.data(resource: EngineMediaResource(item.file._parse().resource)) |> take(1) |> map { resource in
                    return resource.isComplete ? resource.read() : nil
                }
            } else {
                return .single(nil)
            }
        } |> map { data in
            guard let data = data ?? LocalAnimatedSticker.custom_reaction.data else {
                return nil
            }
            return LottieAnimation(compressed: data, key: .init(key: .bundle("custom_\(arc4random64())"), size: size, backingScale: System.backingScale.animationScale, fitzModifier: nil), cachePurpose: .none, playPolicy: .onceEnd)
        } |> deliverOnMainQueue

        let fileSignal = Self.loadFileAndAnimation(context: context, fileId: fileId, size: size)
        disposable.set((combineLatest(signal, fileSignal) |> deliverOnMainQueue).start(next: { [weak self] animation, file in
            guard let self, let statusFile = file.0 else {
                return
            }
            let showsLottie: Bool
            if case .inlinePattern = style {
                self.patternSticker = EmojiFrames.register(file: statusFile, context: context)
                showsLottie = true
            } else {
                self.file = statusFile
                showsLottie = !isDefaultStatusesPackId(statusFile.emojiReference)
            }
            if showsLottie {
                self.setAnimation(animation)
            }
            self.screen.handle("start", [.bool(showsLottie), .double(PlatformClock.now), .string(self.patternSticker?.key ?? "")])
        }))
    }

    private func setAnimation(_ animation: LottieAnimation?) {
        artwork = animation.flatMap { animation in
            FrameSource.shared?.register(animation.frameSourceDescriptor(kind: .lottie)) { deliver in
                deliver(.init(data: animation.compressed))
                return nil
            }.map { ($0, animation) }
        }
        screen.handle("artwork", [.string(artwork?.frames.key ?? ""), .bool(animation?.playPolicy == .once)])
    }

    private func hostedLayer(_ element: any LoomMediaSlot) -> LoomHostedLayer? {
        guard element.image == "layer:reaction.strike", let file else { return nil }
        strike.prepare(context: context, fileId: file.fileId.id, file: file)
        return strike
    }

    static func loadFileAndAnimation(context: any AccountContextProtocol, fileId: Int64, size: CGSize) -> Signal<(TelegramMediaFile?, LottieAnimation?), NoError> {
        EmojiFrames.file(id: fileId, context: context) |> mapToSignal { file in
            guard let file, let emoji = file.customEmojiText else { return .single((file, nil)) }
            return context.reactions.stateValue
            |> take(1) |> mapToSignal { value in
                guard let animation = value?.reactions.first(where: { $0.value == .builtin(emoji) })?.aroundAnimation?._parse() else {
                    return .single((file, nil))
                }
                return context.engine.resources.data(resource: EngineMediaResource(animation.resource))
                |> take(1)
                |> map { data in
                    guard data.isComplete, let bytes = data.read() else { return (file, nil) }
                    let key = LottieAnimationEntryKey(key: .bundle("_status_effect_\(animation.fileId.id)"), size: size, backingScale: System.backingScale.animationScale, mirror: false)
                    return (file, LottieAnimation(compressed: bytes, key: key, cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd))
                }
            }
        }
    }

    static func inlineStickerContent(context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?, keep: @escaping (LoomFrameEmoji) -> Void) -> LayerContent {
        .init { size in
            guard let sticker = LoomFrameEmoji(fileId, file: file, size: size, ink: theme.colors.accent, context: context) else { return SimpleLayer() }
            sticker.nativeContent.frame = CGRect(origin: .zero, size: size)
            sticker.setPlayable(true)
            keep(sticker)
            return sticker.nativeContent
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        if view.superview != nil { triggerOnFinish() }
        release()
    }

    private func release() {
        view.onWindowWillChange = nil
        strike.stop()
        patternSticker = nil
    }
}

private extension ParticleStage {
    func prepare(context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?) {
        onLayout = { [weak self] size in
            let sticker = CustomReactionEffect.inlineStickerContent(context: context, fileId: fileId, file: file) { self?.artwork.append($0) }
            self?.burst(.strike, size: size) { particle, sprite in Self.fill(sprite, with: sticker, size: particle.size) }
        }
    }
}
