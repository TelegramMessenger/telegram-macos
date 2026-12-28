import ChatModeTypes
import Foundation
import InlineStickerLayer
import LocalAnimations
import PlatformServices
import SceneSimulation
import FoundationUtils
import LoomCore
import LoomUI
import InputDataUI
import Postbox
import TelegramCore
import SwiftSignalKit
import LottiePlayer
import TelegramContext
import TelegramUtils

public final class CustomReactionEffect {
    public enum Style {
        case particles
        case inlinePattern(mirrored: Bool)
    }

    public var triggerOnFinish: () -> Void = {}

    public var view: LoomView { screen.view }

    private var screen: LoomEmbeddedScreen!
    private let context: any AccountContextProtocol
    private let fileId: Int64
    private let disposable = MetaDisposable()
    private let player = LottieLayerPlayer(frame: .zero)
    private var playback = ScenePlayback<LottieAnimation>()
    private lazy var lottie = Hosts.current.sizedLayer(player.layer) { [weak self] size in
        guard let self, self.playback.resize(size) else { return }
        self.player.set(self.playback.content, reset: true)
    }
    private let strike = ParticleStage()
    private var file: TelegramMediaFile?
    private var finished = false
    private var leaving: CustomReactionEffect?
    private var zoomToken = 0
    private var zoomCompletion: ((Bool) -> Void)?

    public convenience init?(frame: CGRect, context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile? = nil, style: Style = .particles) {
        self.init(frame: frame, context: context, fileId: fileId, file: file, reaction: CustomReactionEffect.reaction(style), box: nil)
        load(size: CGSize(width: floor(frame.width / 2), height: floor(frame.height / 2)), style: style)
    }

    convenience init?(frame: CGRect, context: any AccountContextProtocol, animation: LottieAnimation, box: CGRect) {
        self.init(frame: frame, context: context, fileId: 0, file: nil, reaction: CustomReactionEffect.lottieReaction, box: box)
        setAnimation(animation)
    }

    private init?(frame: CGRect, context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?, reaction: Value, box: CGRect?) {
        self.context = context
        self.fileId = fileId
        self.file = file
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
        screen.view.passesThroughNonInteractive = true
        screen.view.setAccessibilityElement(false)
        screen.onEvent = { [weak self] name, value in
            switch name {
            case "finished":
                self?.finish()
            case "left":
                self?.leave(animated: false)
            case "zoomed":
                self?.zoomed(value.first?.asInt)
            default:
                break
            }
        }
        screen.view.onWindowWillChange = { [self] window in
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

    private func load(size: CGSize, style: Style) {
        let context = self.context
        let signal: Signal<LottieAnimation?, NoError> = context.engine.stickers.loadedStickerPack(reference: .emojiGenericAnimations, forceActualized: false) |> map { pack -> StickerPackItem? in
            switch pack {
            case let .result(_, items, _):
                for item in items {
                    _ = fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .init(file: item.file._parse()), reference: .standalone(resource: item.file._parse().resource), ranges: nil).start()
                }
                return items.randomElement()
            default:
                return nil
            }
        } |> mapToSignal { item -> Signal<Data?, NoError> in
            if let item = item {
                return context.account.postbox.mediaBox.resourceData(item.file._parse().resource) |> take(1) |> map { resource in
                    return resource.complete ? resource.read() : nil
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
            self.file = statusFile
            let showsLottie: Bool
            if case .inlinePattern = style {
                showsLottie = true
            } else {
                showsLottie = !isDefaultStatusesPackId(statusFile.emojiReference)
            }
            if showsLottie {
                self.setAnimation(animation)
            }
            self.screen.handle("start", [.bool(showsLottie), .double(PlatformClock.now)])
        }))
    }

    private func setAnimation(_ animation: LottieAnimation?) {
        if playback.set(animation) { player.set(animation) }
    }

    private func hostedLayer(_ element: any LoomMediaSlot) -> LoomHostedLayer? {
        switch element.image {
        case "reaction.lottie":
            return lottie
        case "reaction.strike":
            strike.prepare(context: context, fileId: fileId, file: file)
            return strike
        case "reaction.emoji":
            return Hosts.current.sizedLayer(Self.inlineStickerContent(context: context, fileId: fileId, file: file))
        default:
            return nil
        }
    }

    static func loadFileAndAnimation(context: any AccountContextProtocol, fileId: Int64, size: CGSize) -> Signal<(TelegramMediaFile?, LottieAnimation?), NoError> {
        context.inlinePacksContext.load(fileId: fileId) |> mapToSignal { file in
            guard let file, let emoji = file.customEmojiText else { return .single((file, nil)) }
            return context.reactions.stateValue
            |> take(1) |> mapToSignal { value in
                guard let animation = value?.reactions.first(where: { $0.value == .builtin(emoji) })?.aroundAnimation?._parse() else {
                    return .single((file, nil))
                }
                return context.account.postbox.mediaBox.resourceData(animation.resource)
                |> take(1)
                |> map { data in
                    guard data.complete, let bytes = data.read() else { return (file, nil) }
                    let key = LottieAnimationEntryKey(key: .bundle("_status_effect_\(animation.fileId.id)"), size: size, backingScale: System.backingScale.animationScale, mirror: false)
                    return (file, LottieAnimation(compressed: bytes, key: key, cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd))
                }
            }
        }
    }

    static func inlineStickerContent(context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?) -> LayerContent {
        .init { size in
            let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size, checkStatus: true)
            sticker.isPlayable = true
            return sticker
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        if view.superview != nil { triggerOnFinish() }
        release()
    }

    private func release() {
        screen.view.onWindowWillChange = nil
        strike.stop()
    }
}

private extension ParticleStage {
    func prepare(context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?) {
        onLayout = { [weak self] size in
            let sticker = CustomReactionEffect.inlineStickerContent(context: context, fileId: fileId, file: file)
            self?.burst(.strike, size: size) { particle, sprite in Self.fill(sprite, with: sticker, size: particle.size) }
        }
    }
}
