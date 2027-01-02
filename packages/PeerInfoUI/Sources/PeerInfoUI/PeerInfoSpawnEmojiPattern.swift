import Foundation
import TelegramUtils
import Colors
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramCore
import PlatformServices
import LoomCore
import LoomUI
import LoomApp

final class PeerInfoSpawnEmojiPattern {
    private static let document: LoomCore.Document = {
        guard let document = LoomArtwork.document("peer.spawn.motion", bundle: .module) else { preconditionFailure("Missing profile motion document") }
        return document
    }()
    private static let motion = LoomKeyframePlayer(document: document)
    private static let layout = Atomic(value: LoomLayoutPlan(document: document))
    private var shown: (fileId: Int64, color: PlatformColor)?
    private let resolve = MetaDisposable()
    private var registration: EmojiFrameRegistration?
    private var frames: EmojiFirstFrameRequest?
    private var picture: LoomPixelImage?
    let patternLayer = SimpleLayer()

    private var avatarPatternContentLayers:[SimpleLayer] = []
    private var patternColor: PlatformColor = .clear
    var alphaOverride: CGFloat? = nil
    var patternCenter: CGPoint?
    var size: CGSize
    var darkensCover: Bool = false

    init(size: CGSize) {
        self.size = size
        patternLayer.frame = prepare().frame("frame")
        patternLayer.masksToBounds = false
    }

    private func prepare() -> LoomRecord {
        Self.layout.with { $0.evaluate("prepare", [.double(size.width), .double(size.height), .bool(darkensCover)]) }
    }

    func set(fileId: Int64, color: PlatformColor, context: any AccountContextProtocol, animated: Bool) {
        let color: PlatformColor = prepare().layoutName("tint") == "black" ? .black : color
        self.patternColor = color
        if shown?.fileId != fileId || shown?.color != color {
            shown = (fileId, color)
            frames = nil
            let file = context.engine.stickers.resolveInlineStickers(fileIds: [fileId]) |> map { $0[fileId] } |> deliverOnMainQueue
            resolve.set(file.start(next: { [weak self] file in
                if let file { self?.draw(file, color: color, context: context) }
            }))
        }
        updateLayout(size: size, animated: animated)
    }

    private func draw(_ file: TelegramMediaFile, color: PlatformColor, context: any AccountContextProtocol) {
        let paint = file.paintToText ? color : isDefaultStatusesPackId(file.emojiReference) ? theme.colors.accent : nil
        registration = EmojiFrames.register(file: file, context: context)
        frames = registration.flatMap { EmojiFrames.firstFrame(key: $0.key, size: CGSize(width: 64, height: 64)) { [weak self] image in
            guard let image else { return }
            let picture = paint.map { LoomImageTransform.tinted(image, color: $0.cgColor, space: LoomRasterSpace.sRGB) } ?? image
            DispatchQueue.main.async {
                self?.picture = picture
                self?.avatarPatternContentLayers.forEach { $0.contents = picture }
            }
        } }
    }

    var fraction: CGFloat = 0 {
        didSet { updateLayout(size: size) }
    }
    private(set) var scrollPaths: [(layer: LoomHostLayer, path: LoomScrollPath)] = []
    private var gathered: [Value] = []

    func gather(from start: CGFloat, over height: CGFloat) -> Bool {
        let facts: [Value] = [.double(start), .double(height), .bool(darkensCover), alphaOverride.map { .double($0) } ?? .null, .double(ContainerLayout.metric("patternScale"))]
        let placed = facts + [.double(size.width), .double(size.height), .double(Double(patternCenter?.x ?? 0)), .double(Double(patternCenter?.y ?? 0))]
        guard gathered != placed || scrollPaths.count != avatarPatternContentLayers.count else { return false }
        gathered = placed
        fraction = start
        let paths = Self.layout.with { $0.evaluate("gather", facts) }["paths"]?.asList ?? []
        scrollPaths = zip(avatarPatternContentLayers, paths).compactMap { layer, path in LoomScrollPath(path).map { (layer, $0) } }
        return true
    }

    func updateLayout(size: CGSize, animated: Bool = false) {
        self.size = size
        let center = patternCenter.map { Value.list([.double($0.x), .double($0.y)]) }
        let plan = Self.layout.with {
            $0.evaluate("place", [.double(size.width), .double(size.height), center ?? .null, .double(fraction),
                .bool(darkensCover), alphaOverride.map { .double($0) } ?? .null, .double(ContainerLayout.metric("patternScale"))])
        }
        patternLayer.frame = plan.frame("frame")
        let items = plan["items"]?.asList ?? []
        while avatarPatternContentLayers.count > items.count {
            avatarPatternContentLayers.removeLast().removeFromSuperlayer()
        }
        var fades: [(layer: SimpleLayer, from: Float, to: Float)] = []
        for (index, value) in items.enumerated() {
            guard case let .record(item) = value else { return }
            if avatarPatternContentLayers.count == index {
                let layer = SimpleLayer()
                layer.contents = picture
                patternLayer.addSublayer(layer)
                avatarPatternContentLayers.append(layer)
            }
            let layer = avatarPatternContentLayers[index]
            layer.frame = item.frame("frame")
            #if canImport(QuartzCore) && !LOOM_PORTABLE
            layer.setValue(patternColor.cgColor, forKey: "contentsMultiplyColor")
            #else
            layer.contentsTint = patternColor.cgColor
            #endif
            layer.compositingFilter = plan["blend"]?.asString
            let alpha = Float(item.dimension("alpha"))
            let from = animated ? layer.presentation()?.opacity ?? layer.opacity : alpha
            if from != alpha {
                fades.append((layer, from, alpha))
                layer.opacity = 1
            } else {
                layer.opacity = alpha
            }
        }
        guard !fades.isEmpty else { return }
        let tracks: [Value] = fades.map { [.double(Double($0.from)), .double(Double($0.to))] }
        let targets = fades.enumerated().map { LoomKeyframePlayer.Target.play("fade.item.\($0.offset)", on: $0.element.layer) }
        Self.motion.play("fadeItems", [.list(tracks), .double(ContainerLayout.metric("patternFade"))], targets)
        for fade in fades { fade.layer.opacity = fade.to }
    }

    func animateIn(delay: Double = 0) {
        #if canImport(QuartzCore) && !LOOM_PORTABLE
        let offsets: [Value] = avatarPatternContentLayers.map { [.double(-$0.position.x), .double(-$0.position.y)] }
        let items = avatarPatternContentLayers.enumerated().map { LoomKeyframePlayer.Target.play("spawn.item.\($0.offset)", on: $0.element) }
        Self.motion.play("spawnIn", [.list(offsets), .double(delay), .double(ContainerLayout.metric("patternSpawn"))], items + [.play("spawn.container", on: patternLayer)])
        #else
        Self.motion.play("spawnIn", [.null, .double(delay), .double(ContainerLayout.metric("patternSpawn"))], [.play("spawn.container", on: patternLayer)])
        #endif
    }
}
