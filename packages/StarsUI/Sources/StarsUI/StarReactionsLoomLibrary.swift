import AppKit
import HiddenChats
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import MessageUtils
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import Reactions
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum Star_ReactionsSource : Equatable {

    public struct Callback : Equatable {
        public static func == (lhs: Star_ReactionsSource.Callback, rhs: Star_ReactionsSource.Callback) -> Bool {
            return true
        }

        public var value:(Int, TelegramPaidReactionPrivacy, NSRect?)->Void
        public init(value: @escaping (Int, TelegramPaidReactionPrivacy, NSRect?)->Void) {
            self.value = value
        }
    }

    case message(EngineMessage)
    case liveStream(EnginePeer, [GroupCallMessagesContext.TopStarsItem], callback:Callback)

    var isAnonymousInStarReaction: Bool {
        switch self {
        case let .message(message):
            return message._asMessage().isAnonymousInStarReaction
        case .liveStream:
            return false
        }
    }

    var topPeers: [ReactionsMessageAttribute.TopPeer] {
        switch self {
        case let .message(message):
            return message._asMessage().reactionsAttribute?.topPeers ?? []
        case let .liveStream(_, topPeers, _):
            return topPeers.map {
                .init(peerId: $0.peerId, count: Int32($0.amount), isTop: $0.isTop, isMy: $0.isMy, isAnonymous: $0.isAnonymous)
            }
        }
    }

    var mainPeer: Peer? {
        switch self {
        case let .message(message):
            if let peer = message.peers[message.id.peerId] {
                return peer
            }
        case let .liveStream(peer, _, _):
            return peer._asPeer()
        }
        return nil
    }

    var message: Message? {
        switch self {
        case let .message(message):
            return message._asMessage()
        case .liveStream:
            return nil
        }
    }

    func invoke(context: any AccountContextProtocol, count: Int, privacy: TelegramPaidReactionPrivacy, fromRect: NSRect?) {
        switch self {
        case let .message(message):
            context.reactions.sendStarsReaction(message.id, count: count, privacy: privacy, fromRect: fromRect)
        case let .liveStream(_, _, callback):
            callback.value(count, privacy, fromRect)
        }
    }

    func updatePrivacy(context: any AccountContextProtocol, privacy: TelegramPaidReactionPrivacy) {
        switch self {
        case let .message(message):
            _ = context.engine.messages.updateStarsReactionPrivacy(id: message.id, privacy: privacy).startStandalone()
        case .liveStream:
            break
        }
    }
}


public enum StarReactionsLoomLibrary {
    public struct Capabilities {
        public let libraries: LoomLibraries
        public let images: LoomPeerAvatars
        public let layers: LoomHostedLayerFactory
        public let state: [String: Value]
        public let meta: [String: Value]
        public let hostTextRegistry: LoomHostText?
    }

    public static func make(context: any AccountContextProtocol, source: Star_ReactionsSource) -> Capabilities {
        let live: Bool
        if case .liveStream = source {
            live = true
            LiveReactionSliderGesture.registerPlugin()
        } else {
            live = false
        }
        let badgeText = StarsAmountBadgeText()
        let maximum = max(1, Int(context.appConfiguration.getGeneralValue("stars_paid_reaction_amount_max", orElse: 1)))
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { size in
            .avatar(size.width == 50 ? 18 : 13)
        })
        let libraries = LoomLibraries([LoomTelegramLibraries.starReactions])
        var targetPeer = source.mainPeer
        libraries.implementSource("starReactions.details") { _, _, update in
            context.reactions.forceSendStarReactions?()
            let views: Signal<Star_ReactionsSource, NoError>
            switch source {
            case let .message(message):
                views = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: message.id))
                    |> map { $0.map(Star_ReactionsSource.message) ?? source }
            case .liveStream:
                views = .single(source)
            }
            let details = views |> mapToSignal { current -> Signal<Value, NoError> in
                let leaders = leaderboard(current)
                let ids = Set(leaders.compactMap(\.peerId)).union([context.peerId])
                let peers = ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }
                return context.engine.data.get(EngineDataMap(peers))
                    |> deliverOnMainQueue
                    |> map { results in
                        targetPeer = current.mainPeer
                        let ownPeer = (results[context.peerId] ?? nil)?._asPeer() ?? context.myPeer
                        images.update(results.values.compactMap { $0?._asPeer() } + [ownPeer].compactMap { $0 })
                        let mine = leaders.first(where: \.isMine)
                        let identity = mine?.peerId.flatMap { results[$0] ?? nil }
                        return .record([
                            "ready": .bool(true),
                            "title": .string(current.mainPeer?.displayTitle ?? ""),
                            "hasPeer": .bool(current.mainPeer != nil),
                            "showMe": .bool(!current.isAnonymousInStarReaction),
                            "own": peerRecord(context.peerId, peer: ownPeer),
                            "sent": mine.map { .int(Int($0.amount)) } ?? .null,
                            "identity": identity.map { peerRecord($0.id, peer: $0._asPeer()) } ?? .null,
                            "leaders": .list(leaders.prefix(3).enumerated().map { index, leader in
                                let peer = leader.peerId.flatMap { results[$0] ?? nil }
                                return .record([
                                    "key": .int(index),
                                    "peer": peer.map { peerRecord($0.id, peer: $0._asPeer()) } ?? .null,
                                    "mine": .bool(leader.isMine),
                                    "amount": .int(Int(leader.amount)),
                                    "anonymous": .bool(leader.isAnonymous),
                                ])
                            }),
                        ])
                    }
            }
            let disposable = details.start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("starReactions.balance") { _, _, update in
            context.starsContext.load(force: true)
            let disposable = (context.starsContext.state |> deliverOnMainQueue).start(next: { state in
                update(.int(Int(state?.balance.value ?? 0)))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("starReactions.identities") { _, _, update in
            let channels = context.engine.peers.channelsForPublicReaction(useLocalCache: false)
            let disposable = (combineLatest(channels, HiddenChatsContext.context(for: context.account).visibility) |> deliverOnMainQueue).start(next: { channels, visibility in
                let visible = channels.filter { visibility.isVisible($0.id) }
                images.update(visible.map { $0._asPeer() })
                update(.list(visible.map { peerRecord($0.id, peer: $0._asPeer()) }))
            })
            return { disposable.dispose() }
        }
        libraries.implement("starReactions.sliderPosition") { args in
            let limit = max(1, args[1].asInt ?? 1)
            let amount = min(limit, max(1, args[0].asInt ?? 1))
            let mapped = Star_SliderAmount(realValue: amount, maxRealValue: limit, maxSliderValue: limit, isLogarithmic: true)
            return .int(mapped.sliderValue)
        }
        libraries.implement("starReactions.amountAt") { args in
            let limit = max(1, args[1].asInt ?? 1)
            guard limit > 1 else { return .int(1) }
            let position = min(limit, max(0, args[0].asInt ?? 0))
            return .int(Star_SliderAmount(sliderValue: position, maxRealValue: limit, maxSliderValue: limit, isLogarithmic: true).realValue)
        }
        libraries.implement("starReactions.shortCount") { args in
            .string(Int64(args[0].asInt ?? 0).prettyNumber)
        }
        libraries.implement("starReactions.colors") { args in
            let colors = args[0] == .null ? starsGradient : [getStarAmountColorMapping(value: Int64(args[0].asInt ?? 0))]
            return .list((colors.count == 1 ? colors + colors : colors).map { color in
                .string(String(format: "#%06x", color.rgb))
            })
        }
        libraries.implement("starReactions.inlineStar") { args in
            let text = args[0].text
            guard let marker = text.range(of: clown) else { return .list([.record(["text": .string(text)])]) }
            let star: Value = args[1].text.hasPrefix("lottie:") || args[1].text.hasPrefix("image:") ? .record(["text": .string(clown), "emoji": args[1]]) : .record(["text": .string(clown), "image": args[1]])
            return .list([
                .record(["text": .string(String(text[..<marker.lowerBound]))]),
                star,
                .record(["text": .string(String(text[marker.upperBound...]))]),
            ])
        }
        libraries.implement("starReactions.badgeLayout") { args in
            badgeText.record(args[0].text)
        }
        libraries.implementAction("starReactions.haptic") { _, _ in
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        }
        libraries.implementAction("starReactions.updatePrivacy") { args, _ in
            source.updatePrivacy(context: context, privacy: privacy(args[0], ownId: context.peerId))
        }
        libraries.implementAction("starReactions.topUp") { args, _ in
            guard let peer = targetPeer, let amount = args[0].asInt else { return }
            showStarsTopup(context: context, source: .purchase(.init(peer), Int64(amount)), for: context.window)
        }
        libraries.implementAction("starReactions.send") { args, call in
            guard let amount = args[0].asInt, (1...maximum).contains(amount) else { return }
            var rect: NSRect?
            if let view = call.origin as? LoomView, let element = view.element(id: args[2].text) {
                rect = view.convert(view.rect(of: element), to: nil)
            }
            source.invoke(context: context, count: amount, privacy: privacy(args[1], ownId: context.peerId), fromRect: rect)
        }
        libraries.implementAction("starReactions.openSender") { args, _ in
            guard let id = Int64(args[0].text) else { return }
            AppActions.perform(.starsOpenPeerInfo, context, PeerId(id))
        }

        let layers: LoomHostedLayerFactory = { element in
            let name = element.style.image
            if name == "reactionBadge" { return BadgeLayer(live: live) }
            if name == "reactionSparkles" { return SparklesLayer(color: live ? .white : NSColor(0xffbe27)) }
            if name == "reactionSliderSparkles" { return SliderSparklesLayer(color: live ? .white : NSColor(0xffbe27)) }
            if name == "reactionLiveSparkles" { return SparklesLayer(color: .white) }
            return nil
        }
        return Capabilities(libraries: libraries, images: images, layers: layers,
                            state: ["live": .bool(live), "maximum": .int(maximum), "showMe": .bool(!source.isAnonymousInStarReaction)],
                            meta: ["analytics": .string(live ? "stories.live.stars" : "stars.reaction")],
                            hostTextRegistry: badgeText.registry)
    }

    public static let liveLayers: LoomHostedLayerFactory = { element in
        switch element.style.image {
        case "reactionBadge": return BadgeLayer(live: true)
        case "reactionSparkles": return SparklesLayer(color: .white)
        case "reactionSliderSparkles": return SliderSparklesLayer(color: .white)
        default: return nil
        }
    }

    private struct Leader {
        let peerId: PeerId?
        let amount: Int64
        let isMine: Bool
        let isAnonymous: Bool
    }

    private static func leaderboard(_ source: Star_ReactionsSource) -> [Leader] {
        switch source {
        case .message:
            return source.topPeers.map { .init(peerId: $0.peerId, amount: Int64($0.count), isMine: $0.isMy, isAnonymous: $0.isAnonymous) }
        case let .liveStream(_, leaders, _):
            return leaders.map { .init(peerId: $0.peerId, amount: $0.amount, isMine: $0.isMy, isAnonymous: $0.isAnonymous) }
        }
    }

    private static func peerRecord(_ id: PeerId, peer: Peer?) -> Value {
        .record([
            "id": .string(String(id.toInt64())),
            "title": .string(peer?.displayTitle ?? ""),
            "name": .string(peer?.compactDisplayTitle ?? ""),
            "avatar": .string(LoomPeerAvatars.name(id)),
        ])
    }

    private static func privacy(_ value: Value, ownId: PeerId) -> TelegramPaidReactionPrivacy {
        guard let rawId = Int64(value.text) else { return .anonymous }
        let id = PeerId(rawId)
        return id == ownId ? .default : .peer(id)
    }

    private final class BadgeLayer: LoomHostedLayer {
        private let gradient = CAGradientLayer()
        private let standardPlate: CALayer?
        var layer: CALayer { standardPlate ?? gradient }
        private let shape = CAShapeLayer()
        private let live: Bool

        init(live: Bool) {
            self.live = live
            if live {
                standardPlate = nil
            } else {
                let plate = CALayer()
                standardPlate = plate
                plate.addSublayer(gradient)
                shape.fillColor = NSColor.red.cgColor
                shape.transform = CATransform3DMakeScale(1, -1, 1)
            }
            gradient.colors = starsGradient.map(\.cgColor)
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.2)
            gradient.mask = shape
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            if !live {
                let badgeFrame = CGRect(x: 0, y: 9, width: size.width, height: 48)
                gradient.contentsScale = scale
                shape.contentsScale = scale
                gradient.frame = badgeFrame.insetBy(dx: 0, dy: -10)
                shape.frame = gradient.bounds.focus(badgeFrame.size)
                shape.path = generateRoundedRectWithTailPath(rectSize: badgeFrame.size, tailPosition: element.style.value)
                return
            }
            let color = theme.color(element.style.tint, default: "accent")
            gradient.colors = [color, color]
            shape.frame = layer.bounds
            var flip = CGAffineTransform(translationX: 0, y: 57).scaledBy(x: 1, y: -1)
            shape.path = generateRoundedRectWithTailPath(rectSize: CGSize(width: size.width, height: 48), tailPosition: element.style.value).copy(using: &flip)
        }
    }

    private final class SparklesLayer: LoomHostedLayer {
        private let effect = StarsButtonEffectLayer()
        var layer: CALayer { effect }

        init(color: NSColor) {
            effect.color = color
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            effect.update(size: size)
        }
    }

    private final class SliderSparklesLayer: LoomHostedLayer {
        private let clip = CALayer()
        private let emitter = CAEmitterLayer()
        private var position: CGPoint?
        var layer: CALayer { clip }

        init(color: NSColor) {
            clip.masksToBounds = true
            if #available(macOS 10.15, *) { clip.cornerCurve = .continuous }
            clip.addSublayer(emitter)
            emitter.emitterShape = .circle
            emitter.emitterSize = CGSize(width: 10, height: 5)
            emitter.emitterMode = .outline
            let cell = CAEmitterCell()
            cell.name = "emitter"
            cell.contents = TelegramThemeHooks.shared.image(.starReactionParticle).precomposed(.white)
            cell.birthRate = 20
            cell.lifetime = 2.7
            cell.velocity = 30
            cell.velocityRange = 3
            cell.scale = 0.15
            cell.scaleRange = 0.08
            cell.emissionRange = .pi * 2
            cell.setValue(3.0, forKey: "mass")
            cell.setValue(2.0, forKey: "massRange")
            let colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.35).cgColor, color.cgColor, color.cgColor, color.withAlphaComponent(0).cgColor]
            let behavior = createEmitterBehavior(type: "colorOverLife")
            behavior.setValue(colors, forKey: "colors")
            cell.setValue([behavior], forKey: "emitterBehaviors")
            emitter.emitterCells = [cell]
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            clip.cornerRadius = size.height / 2
            emitter.frame = CGRect(origin: .zero, size: size)
            let point = CGPoint(x: element.style.value, y: size.height / 2)
            if position != point {
                emitter.emitterPosition = point
                position = point
            }
        }
    }
}

public final class StarsAmountBadgeText {
    public let registry: LoomHostText
    private var cached: (label: String, font: NSFont, record: Value)?

    public init(registry: LoomHostText = LoomHostText(limit: 1, keepsTextForRegistration: true)) {
        self.registry = registry
    }

    public func record(_ label: String) -> Value {
        let font = NSFont.avatar(25)
        if let cached, cached.label == label, cached.font == font {
            return cached.record
        }
        let text = NSAttributedString.initialize(string: label, color: .white, font: font)
        let layout = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural)
        let size = layout?.size ?? .zero
        let spans: [Value]
        if let layout {
            let generation = registry.register("amount", layout.withFixedColors())
            spans = [.record(["text": .string(label), "host": "amount", "gen": .int(Int(generation))])]
        } else {
            registry.unregister("amount")
            spans = []
        }
        let content = 32 + size.width
        let width = max(100, content + 30)
        let contentHeight = max(30, size.height)
        let inset: CGFloat = round((width - content) / 2)
        let textTop: CGFloat = 10 + round((contentHeight - size.height) / 2)
        let starTop: CGFloat = 8 + round((contentHeight - 30) / 2)
        let record: Value = .record([
            "width": .double(Double(width)), "inset": .double(Double(inset)),
            "textWidth": .double(Double(size.width)), "textHeight": .double(Double(size.height)),
            "textTop": .double(Double(textTop)),
            "starTop": .double(Double(starTop)), "spans": .list(spans),
        ])
        cached = (label, font, record)
        return record
    }
}

final class LiveReactionSliderGesture: LoomViewPlugin {
    struct Configuration {
        let analytics: String
        let isActive: (LoomView) -> Bool
        let sliderId: String
        let knobId: String
        let pointerSlot: String
        let wheelHandler: String
    }

    static let reactions = Configuration(
        analytics: "stars.reaction",
        isActive: { $0.runtime.value(of: "live") == .bool(true) },
        sliderId: "amount", knobId: "slider-knob", pointerSlot: "liveSliderPointer", wheelHandler: "liveSliderWheel"
    )

    static let auctionBid = Configuration(
        analytics: "gifts.auction.bid",
        isActive: { $0.runtime.value(of: "custom") != .bool(true) },
        sliderId: "slider", knobId: "bidKnob", pointerSlot: "sliderPointer", wheelHandler: "sliderWheel"
    )

    private static let registration: Void = {
        for configuration in [reactions, auctionBid] {
            LoomPlugins.register { view, document in
                guard document.meta["analytics"] == .string(configuration.analytics), configuration.isActive(view) else { return nil }
                return LiveReactionSliderGesture(configuration, handlesWheel: document.handlers.contains { $0.name == configuration.wheelHandler })
            }
        }
    }()

    private let configuration: Configuration
    private let handlesWheel: Bool
    private weak var slider: Element?
    private var didDrag = false

    private init(_ configuration: Configuration, handlesWheel: Bool) {
        self.configuration = configuration
        self.handlesWheel = handlesWheel
    }

    static func registerPlugin() {
        _ = registration
    }

    func didRender(_ view: LoomView) {}
    func transform(for element: Element) -> CATransform3D? { nil }

    func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool {
        slider = nil
        didDrag = false
        guard let control = view.interactiveElement(at: point),
              control.kind == .slider, control.style.id == configuration.sliderId,
              let knob = view.element(id: configuration.knobId) else { return false }
        slider = control
        let thumb = view.rect(of: knob)
        updatePointer(view, slider: control, thumb: thumb, point: point, maySnap: !thumb.contains(point))
        return false
    }

    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        guard let slider, view.element(id: configuration.sliderId) === slider,
              let knob = view.element(id: configuration.knobId) else { return false }
        updatePointer(view, slider: slider, thumb: view.rect(of: knob), point: point, maySnap: !didDrag)
        didDrag = true
        return false
    }

    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        if slider != nil {
            slider = nil
            view.runtime.set(configuration.pointerSlot, .null)
        }
        return false
    }

    func detach(_ view: LoomView) {
        slider = nil
        didDrag = false
    }

    func scrollWheel(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool {
        guard handlesWheel, let control = view.deepestElement(at: point, where: {
            $0.kind == .slider && $0.style.id == self.configuration.sliderId
        }) else { return false }

        view.window?.scrollWheel(with: event)
        let delta = event.scrollingDeltaX - event.scrollingDeltaY
        let progress = min(max(0, control.style.value + Double(delta) * 0.01), 1)
        return view.runtime.handle(configuration.wheelHandler, [.double(progress)])
    }

    private func updatePointer(_ view: LoomView, slider: Element, thumb: CGRect, point: CGPoint, maySnap: Bool) {
        let track = view.rect(of: slider)
        let inset = thumb.width / 2
        var windowPoint = view.convert(point, to: nil)
        windowPoint.x -= inset
        let x = view.convert(windowPoint, from: nil).x - track.minX
        let fraction = max(0, min(1, x / max(1, track.width - inset)))
        view.runtime.set(configuration.pointerSlot, .record(["fraction": .double(Double(fraction)), "maySnap": .bool(maySnap)]))
    }
}
