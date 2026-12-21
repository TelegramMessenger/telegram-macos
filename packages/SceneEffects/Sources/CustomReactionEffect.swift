import Foundation
import QuartzCore
import LoomAppKit; import FoundationUtils
import LoomCore
import LoomUI
import InputDataUI
import Postbox
import TelegramCore
import SwiftSignalKit
import LottiePlayer
import TelegramContext

public final class CustomReactionEffect {
    public enum Style {
        case particles
        case inlinePattern(mirrored: Bool)
    }

    public var triggerOnFinish: () -> Void = {}

    public var view: LoomView {
        return screen.view
    }

    private var screen: LoomEmbeddedScreen!
    private let context: any AccountContextProtocol
    private let fileId: Int64
    private let disposable = MetaDisposable()
    private let lottie = CustomReactionLottieLayer()
    private let strike = CustomReactionStrikeLayer()
    private var file: TelegramMediaFile?
    private var finished = false
    private var zoomToken = 0
    private var zoomCompletion: ((Bool) -> Void)?

    public convenience init?(frame: CGRect, context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile? = nil, style: Style = .particles) {
        self.init(frame: frame, context: context, fileId: fileId, file: file, reaction: CustomReactionEffect.reaction(style), box: nil)
        load(size: NSMakeSize(floor(frame.width / 2), floor(frame.height / 2)), style: style)
    }

    convenience init?(frame: CGRect, context: any AccountContextProtocol, animation: LottieAnimation, box: CGRect) {
        self.init(frame: frame, context: context, fileId: 0, file: nil, reaction: CustomReactionEffect.lottieReaction, box: box)
        lottie.set(animation)
    }

    private init?(frame: CGRect, context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?, reaction: Value, box: CGRect?) {
        self.context = context
        self.fileId = fileId
        self.file = file
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return nil
        }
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
        screen.handle("zoom", [.double(Double(from)), .double(Double(to)), .double(duration), .bool(spring), .double(CACurrentMediaTime()), .int(zoomToken)])
    }

    private func zoomed(_ token: Int?) {
        guard token == zoomToken, let completion = zoomCompletion else {
            return
        }
        zoomCompletion = nil
        completion(true)
    }

    private static func burstCopies() -> [Value] {
        let count = Int(ceil(ReactionBurstPattern.duration * 120)) + 1
        return (0 ..< ReactionBurstPattern.copyCount).map { copy in
            let samples = (0 ..< count).map { index in
                ReactionBurstPattern.sample(copy: copy, frame: ReactionBurstPattern.frameCount * CGFloat(index) / CGFloat(count - 1))
            }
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

    private func load(size: NSSize, style: Style) {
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
            guard let data = data ?? SceneEffectsHooks.shared.customReactionFallbackData() else {
                return nil
            }
            return LottieAnimation(compressed: data, key: .init(key: .bundle("custom_\(arc4random64())"), size: size, backingScale: Int(System.backingScale), fitzModifier: nil), cachePurpose: .none, playPolicy: .onceEnd)
        } |> deliverOnMainQueue

        let fileSignal = SceneEffectsHooks.shared.loadCustomReactionFileAndAnimation(context, fileId, size)
        disposable.set((combineLatest(signal, fileSignal) |> deliverOnMainQueue).start(next: { [weak self] animation, file in
            guard let self, let statusFile = file.0 else {
                return
            }
            self.file = statusFile
            let showsLottie: Bool
            if case .inlinePattern = style {
                showsLottie = true
            } else {
                showsLottie = !SceneEffectsHooks.shared.isDefaultStatusesPack(statusFile)
            }
            if showsLottie {
                self.lottie.set(animation)
            }
            self.screen.handle("start", [.bool(showsLottie), .double(CACurrentMediaTime())])
        }))
    }

    private func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        switch element.style.image {
        case "reaction.lottie":
            return lottie
        case "reaction.strike":
            strike.prepare(context: context, fileId: fileId, file: file)
            return strike
        case "reaction.emoji":
            let context = self.context, fileId = self.fileId, file = self.file
            return CustomReactionEmojiLayer { size in
                SceneEffectsHooks.shared.makeInlineStickerLayer(context, fileId, file, size)
            }
        default:
            return nil
        }
    }

    private func finish() {
        guard !finished else {
            return
        }
        finished = true
        if view.superview != nil {
            triggerOnFinish()
        }
        release()
    }

    private func release() {
        screen.view.onWindowWillChange = nil
        strike.stop()
    }
}

private final class CustomReactionLottieLayer: LoomHostedLayer {
    private let player = LottieLayerPlayer(frame: .zero)
    private var animation: LottieAnimation?
    private var size: CGSize = .zero

    var layer: CALayer {
        return player.layer
    }

    func set(_ animation: LottieAnimation?) {
        self.animation = animation
        if size != .zero {
            player.set(animation)
        }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard self.size != size else {
            return
        }
        self.size = size
        player.layer.bounds = CGRect(origin: .zero, size: size)
        player.set(animation, reset: true)
    }
}

private final class CustomReactionEmojiLayer: LoomHostedLayer {
    let layer: CALayer = SimpleLayer()
    private let make: (CGSize) -> CALayer
    private var sticker: CALayer?

    init(_ make: @escaping (CGSize) -> CALayer) {
        self.make = make
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard sticker == nil, size.width > 0 else {
            return
        }
        let sticker = make(size)
        sticker.frame = CGRect(origin: .zero, size: size)
        layer.addSublayer(sticker)
        self.sticker = sticker
    }
}
