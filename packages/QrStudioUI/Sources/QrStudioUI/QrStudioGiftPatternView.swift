import ImageDecodeXPC
import Foundation
import LoomApp
import LoomUI; import Colors
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import UniqueGiftBackground

struct QrStudioGift: Equatable {
    let id: Int64
    let gift: StarGift.UniqueGift
    let model: TelegramMediaFile
    let frame: EmojiFrameRegistration?
    let pattern: TelegramMediaFile
    let inner, outer, patternColor, text, ink: QrStudioColor

    static func ==(lhs: QrStudioGift, rhs: QrStudioGift) -> Bool { lhs.id == rhs.id }
}

func qrStudioGiftDisc(inner: QrStudioColor, outer: QrStudioColor) -> LoomPixelImage? {
    qrStudioInkImage("qr.gift", state: ["inner": .string(inner.hex), "outer": .string(outer.hex)])
}

func qrStudioGiftDiscRect(center: CGPoint, scale: CGFloat) -> CGRect {
    CGRect(x: center.x, y: center.y, width: 0, height: 0).insetBy(dx: -500 * scale, dy: -500 * scale)
}

private final class QrStudioGiftSymbolNode {
    let layer = qrStudioSpriteLayer(side: 21.0)
    var shine: SimpleLayer?
    var isUsed = false
}

final class QrStudioGiftPatternView: QrStudioBackgroundContent {
    private static let modelSide: CGFloat = 94.0
    private static let symbolSide: CGFloat = 21.0

    let layer = qrStudioMakeRootLayer(masksToBounds: false)
    let wantsFullFrameRate = true

    private let gift: QrStudioGift
    private let gradientLayer = SimpleLayer()
    private let discLayer = SimpleLayer()
    private let symbolsLayer = SimpleLayer()
    private let shinesLayer = SimpleLayer()
    private let modelsLayer = SimpleLayer()
    private var modelAnimation: QrStudioPhasedAnimation?
    private var modelLayers: [Int64: SimpleLayer] = [:]
    private var symbolNodes: [Int64: QrStudioGiftSymbolNode] = [:]
    private var reusableSymbolNodes: [QrStudioGiftSymbolNode] = []
    private var symbolPlaceholder: ImageDecodeTask?
    private var symbolImage: LoomPixelImage?
    private var shineImage: LoomPixelImage?
    private let symbolDisposable = MetaDisposable()

    private var size = CGSize.zero
    private var revealCenter = CGPoint.zero
    private var bornAt: Double = -10.0
    private var shownAt: Double?
    private var isVisible = true

    init(context: any AccountContextProtocol, gift: QrStudioGift) {
        self.gift = gift
        self.layer.backgroundColor = gift.outer.cgColor
        self.gradientLayer.masksToBounds = true
        self.discLayer.contents = qrStudioGiftDisc(inner: gift.inner, outer: gift.outer)
        self.gradientLayer.addSublayer(self.discLayer)
        for sublayer in [self.gradientLayer, self.symbolsLayer, self.shinesLayer, self.modelsLayer] { self.layer.addSublayer(sublayer) }

        let animation = QrStudioPhasedAnimation(context: context, file: gift.model, pointSize: CGSize(width: Self.modelSide, height: Self.modelSide), placeholderColor: gift.patternColor.platformColor.withAlphaComponent(0.55))
        if animation.hasPreview { shownAt = QrStudioClock.now }
        else { animation.onFirstFrame = { [weak self] in self?.shownAt = QrStudioClock.now } }
        self.modelAnimation = animation

        if let cached = UniqueGiftPatternGlyphs.shared.cachedGlyph(fileId: UniqueGiftBackgroundContent.Pattern.file(gift.pattern).fileId) {
            self.applySymbolTemplate(cached.template, animated: false)
        } else {
            symbolPlaceholder = qrStudioStickerPlaceholder(file: gift.pattern, size: CGSize(width: 48, height: 48), scale: 2, color: .white) { [weak self] image in
                guard let self, self.symbolImage == nil else { return }
                self.applySymbolTemplate(image, animated: false)
            }
            self.symbolDisposable.set((UniqueGiftPatternGlyphs.shared.glyph(context: context, pattern: .file(gift.pattern)) |> deliverOnMainQueue).start(next: { [weak self] in
                self?.applySymbolTemplate($0.template, animated: true)
            }))
        }
    }

    deinit { self.symbolDisposable.dispose() }

    private func applySymbolTemplate(_ template: LoomPixelImage, animated: Bool) {
        self.symbolImage = qrStudioTinted(template, color: self.gift.patternColor.platformColor)
        self.shineImage = qrStudioTinted(template, color: self.gift.text.platformColor)
        for node in self.symbolNodes.values {
            if animated { qrStudioFade(node.layer) }
            node.layer.contents = self.symbolImage
            node.shine?.contents = self.shineImage
        }
    }

    func update(size: CGSize, revealCenter: CGPoint) {
        self.revealCenter = revealCenter
        guard self.size != size, size.width > 0.0, size.height > 0.0 else { return }
        self.size = size
        let frame = CGRect(origin: .zero, size: size)
        qrStudioNoActions {
            self.gradientLayer.frame = frame
            self.discLayer.frame = qrStudioGiftDiscRect(center: CGPoint(x: size.width * 0.5, y: size.height * 0.5), scale: 1)
            self.symbolsLayer.frame = frame
            self.shinesLayer.frame = frame
            self.modelsLayer.frame = frame
        }
    }

    func beginReveal(at time: Double) { self.bornAt = time }

    func setVisible(_ isVisible: Bool) {
        self.isVisible = isVisible
        self.modelAnimation?.setPaused(!isVisible)
    }

    private func symbolNode(for key: Int64) -> QrStudioGiftSymbolNode {
        if let current = self.symbolNodes[key] { return current }
        let node = self.reusableSymbolNodes.popLast() ?? QrStudioGiftSymbolNode()
        node.layer.contents = self.symbolImage
        self.symbolsLayer.addSublayer(node.layer)
        if let shine = node.shine {
            shine.contents = self.shineImage
            self.shinesLayer.addSublayer(shine)
        }
        self.symbolNodes[key] = node
        return node
    }

    private func shineLayer(for node: QrStudioGiftSymbolNode) -> SimpleLayer {
        if let current = node.shine { return current }
        let shine = qrStudioSpriteLayer(side: Self.symbolSide)
        shine.compositingFilter = "plusL"
        shine.contents = self.shineImage
        self.shinesLayer.addSublayer(shine)
        node.shine = shine
        return shine
    }

    func tick(time: Double, page: QrStudioPage) {
        guard self.isVisible, self.size.width > 0.0, self.size.height > 0.0,
              let sprites = page.sprites(size: self.size, revealCenter: self.revealCenter, time: time, bornAt: self.bornAt, shownAt: self.shownAt) else { return }

        qrStudioNoActions {
            for node in self.symbolNodes.values { node.isUsed = false }

            var usedKeys = Set<Int64>()
            for sprite in sprites {
                let point = CGPoint(x: sprite.x, y: sprite.y), transform = qrStudioSpriteTransform(scale: sprite.scale, degrees: sprite.degrees)
                guard sprite.kind == 0 else {
                    usedKeys.insert(sprite.key)
                    let modelLayer = self.modelLayers[sprite.key] ?? {
                        let l = qrStudioSpriteLayer(side: Self.modelSide)
                        self.modelsLayer.addSublayer(l)
                        self.modelLayers[sprite.key] = l
                        self.modelAnimation?.attach(l, group: Int(sprite.group))
                        return l
                    }()
                    modelLayer.position = point
                    modelLayer.opacity = sprite.opacity
                    modelLayer.setAffineTransform(transform)
                    continue
                }

                let node = self.symbolNode(for: sprite.key)
                node.isUsed = true
                node.layer.position = point
                node.layer.opacity = sprite.opacity
                node.layer.setAffineTransform(transform)

                if sprite.light > 0.0 {
                    let shineLayer = self.shineLayer(for: node)
                    shineLayer.isHidden = false
                    shineLayer.position = point
                    shineLayer.opacity = sprite.light
                    shineLayer.setAffineTransform(transform)
                } else if let shineLayer = node.shine, !shineLayer.isHidden {
                    shineLayer.isHidden = true
                }
            }

            for (key, node) in self.symbolNodes where !node.isUsed {
                node.layer.removeFromSuperlayer()
                if let shine = node.shine { shine.isHidden = true; shine.removeFromSuperlayer() }
                self.reusableSymbolNodes.append(node)
                self.symbolNodes.removeValue(forKey: key)
            }

            for (key, modelLayer) in self.modelLayers where !usedKeys.contains(key) {
                self.modelAnimation?.detach(modelLayer)
                modelLayer.removeFromSuperlayer()
                self.modelLayers.removeValue(forKey: key)
            }
        }
    }
}
