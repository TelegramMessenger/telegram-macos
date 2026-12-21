import Cocoa
import TelegramUtils
import LoomAppKit; import ColorEquality; import Colors
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import LoomCore
import LoomUI
#if SHARE
import InlineStickersShare
#endif

public final class PeerInfoSpawnEmojiPattern {
    private static let document: LoomCore.Document = {
        guard let document = LoomArtwork.document("peer.spawn.motion", bundle: .module) else { preconditionFailure("Missing profile motion document") }
        return document
    }()
    private static let motion = LoomKeyframePlayer(document: document)
    private static let layout = Atomic(value: LoomLayoutPlan(document: document))
    private var patternTarget: InlineStickerItemLayer?

    private let avatarBackgroundPatternContainer: CALayer = SimpleLayer()

    public var patternLayer: CALayer {
        return avatarBackgroundPatternContainer
    }

    private var avatarPatternContentLayers:[SimpleLayer] = []
    private var patternColor: NSColor = .clear

    public var alphaOverride: CGFloat? = nil
    public var patternCenter: CGPoint?
    public var size: NSSize

    public var darkensCover: Bool = false

    public init(size: NSSize) {
        self.size = size
        avatarBackgroundPatternContainer.frame = prepare().frame("frame")
        avatarBackgroundPatternContainer.masksToBounds = false
    }

    private func prepare() -> LoomRecord {
        Self.layout.with { $0.evaluate("prepare", [.double(size.width), .double(size.height), .bool(darkensCover)]) }
    }

    public func set(fileId: Int64, tint: CGColor, context: any AccountContextProtocol, inlinePacksContext: InlineStickersContext, animated: Bool) {
        set(fileId: fileId, color: NSColor(cgColor: tint) ?? .black, context: context, inlinePacksContext: inlinePacksContext, animated: animated)
    }

    public func set(fileId: Int64, color: NSColor, context: any AccountContextProtocol, inlinePacksContext: InlineStickersContext, animated: Bool) {
        let color: NSColor = prepare().layoutName("tint") == "black" ? .black : color
        self.patternColor = color
        if patternTarget?.fileId != fileId || patternTarget?.textColor != color {
            let patternTarget:InlineStickerItemLayer = .init(account: context.account, inlinePacksContext: inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: clown), size: NSMakeSize(64, 64), playPolicy: .loop, textColor: color, contentDidUpdate: { [weak self] content in
                self?.updatePatternLayerImages(content)
            })
            patternTarget.noDelayBeforeplay = true
            patternTarget.isPlayable = true

            self.patternTarget = patternTarget
        }
        let transition: ContainedViewLayoutTransition
        if animated {
            transition = .animated(duration: ContainerLayout.metric("patternFade"), curve: ContainerLayout.curve("patternFadeCurve"))
        } else {
            transition = .immediate
        }
        updateLayout(size: size, transition: transition)
    }

    public var fraction: CGFloat = 0 {
        didSet {
            self.updateLayout(size: self.size, transition: .immediate)
        }
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        let center = patternCenter.map { Value.list([.double($0.x), .double($0.y)]) }
        let plan = Self.layout.with {
            $0.evaluate("place", [.double(size.width), .double(size.height), center ?? .null, .double(fraction),
                .bool(darkensCover), alphaOverride.map { .double($0) } ?? .null, .double(ContainerLayout.metric("patternScale"))])
        }
        avatarBackgroundPatternContainer.frame = plan.frame("frame")
        let items = plan["items"]?.asList ?? []
        while avatarPatternContentLayers.count > items.count {
            avatarPatternContentLayers.removeLast().removeFromSuperlayer()
        }
        for (index, value) in items.enumerated() {
            guard case let .record(item) = value else { return }
            if avatarPatternContentLayers.count == index {
                let layer = SimpleLayer()
                layer.contents = patternTarget?.contents
                avatarBackgroundPatternContainer.addSublayer(layer)
                avatarPatternContentLayers.append(layer)
            }
            let layer = avatarPatternContentLayers[index]
            layer.frame = item.frame("frame")
            layer.setValue(patternColor.cgColor, forKey: "contentsMultiplyColor")
            layer.compositingFilter = plan["blend"]?.asString
            transition.updateAlpha(layer: layer, alpha: item.dimension("alpha"))
        }
    }

    public func animateIn(delay: Double = 0) {
        let offsets: [Value] = avatarPatternContentLayers.map { [.double(-$0.position.x), .double(-$0.position.y)] }
        let items = avatarPatternContentLayers.enumerated().map { LoomKeyframePlayer.Target.play("spawn.item.\($0.offset)", on: $0.element) }
        Self.motion.play("spawnIn", [.list(offsets), .double(delay), .double(ContainerLayout.metric("patternSpawn"))], items + [.play("spawn.container", on: avatarBackgroundPatternContainer)])
    }

    private func updatePatternLayerImages(_ image: CGImage) {
        for layer in avatarPatternContentLayers {
            layer.contents = image
        }
    }
}
