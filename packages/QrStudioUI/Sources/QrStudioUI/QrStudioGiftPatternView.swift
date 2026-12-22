import ImageDecodeXPC
import Foundation
import CoreGraphics
import LoomCore
import LoomUI
import LoomAppKit; import Colors
import SwiftSignalKit
import TelegramContext

private let qrStudioGiftDocument: Document? = Bundle.module.url(forResource: "qr.gift", withExtension: "loomb", subdirectory: "Loom")
    .flatMap { try? Data(contentsOf: $0) }
    .flatMap { try? Document(data: $0, limits: .bundled) }

func qrStudioGiftDisc(inner: QrStudioColor, outer: QrStudioColor) -> CGImage? {
    guard let document = qrStudioGiftDocument else { return nil }
    let ink = LoomContextInk(document: document, trust: .app)
    ink.prepare(state: ["inner": .string(qrStudioHex(inner)), "outer": .string(qrStudioHex(outer))], size: CGSize(width: CGFloat.infinity, height: CGFloat.infinity), theme: .light)
    return ink.renderedImage(scale: 1, colorSpace: qrStudioSRGB)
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
    private struct Spot {
        var point: CGPoint
        var side: CGFloat
        var angle: Double
        var hash: Double
        var key: Int64
    }

    private static let velocity = CGVector(dx: -2.5, dy: -4.0)
    private static let symbols = QrStudioLattice(dx: 44.0, dy: 38.0, velocity: velocity, lag: 0.03 ... 0.16, orbit: 2.0 ... 7.0)
    private static let stickers = QrStudioLattice(dx: 170.0, dy: 150.0, velocity: velocity, lag: 0.06 ... 0.2, orbit: 5.0 ... 12.0)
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
    private var symbolImage: CGImage?
    private var shineImage: CGImage?
    private let symbolDisposable = MetaDisposable()

    private var size = CGSize.zero
    private var revealCenter = CGPoint.zero
    private var bornAt: Double = -10.0
    private var shownAt: Double?
    private var isVisible = true

    private static func spot(_ cell: QrStudioLattice.Cell) -> Spot {
        let h = cell.hash
        return Spot(
            point: CGPoint(x: cell.point.x + CGFloat(qrStudioFract(h * 3.7) - 0.5) * 76.0, y: cell.point.y + CGFloat(qrStudioFract(h * 5.3) - 0.5) * 64.0),
            side: 62.0 + 32.0 * CGFloat(qrStudioFract(h * 11.9)),
            angle: (qrStudioFract(h * 17.3) - 0.5) * 22.0,
            hash: h,
            key: cell.key
        )
    }

    private static func modelPoint(_ spot: Spot, time: Double) -> CGPoint {
        CGPoint(x: spot.point.x, y: spot.point.y + CGFloat(3.0 * sin(time * 0.35 + spot.hash * 2.0 * .pi)))
    }

    private static func symbolPose(hash h: Double) -> (side: Double, degrees: Double) {
        let h5 = qrStudioFract(h * 41.9)
        return (21.0 * (0.55 + 0.75 * h5 * h5), (qrStudioFract(h * 7.31) - 0.5) * 70.0)
    }

    private static func symbolPosition(for cell: QrStudioLattice.Cell, spots: [Spot]) -> CGPoint? {
        guard qrStudioFract(cell.hash * 23.17) > 0.24 else { return nil }
        let raw = CGPoint(x: cell.point.x + CGFloat(qrStudioFract(cell.hash * 3.1) - 0.5) * 38.0, y: cell.point.y + CGFloat(qrStudioFract(cell.hash * 6.7) - 0.5) * 32.0)
        return spots.contains(where: { hypot($0.point.x - raw.x, $0.point.y - raw.y) < $0.side * 0.66 }) ? nil : raw
    }

    static func canonicalExportItems(size: CGSize) -> [QrStudioExportPatternItem] {
        let squeeze = QrStudioEdgeSqueeze(size: size), drift = QrStudioDrift(), tilt = SIMD2<Double>(0.0, 0.0)
        let spots = stickers.cells(in: size, at: 0.0, offset: .zero, margin: squeeze.margin + 60.0, drift: drift, tilt: tilt).map(spot)
        var items = spots.map {
            QrStudioExportPatternItem(content: .model, point: modelPoint($0, time: 0.0), side: $0.side, degrees: $0.angle, hash: $0.hash)
        }
        for cell in symbols.cells(in: size, at: 0.0, offset: .zero, margin: squeeze.margin, drift: drift, tilt: tilt) {
            guard let raw = symbolPosition(for: cell, spots: spots) else { continue }
            let pose = symbolPose(hash: cell.hash)
            items.append(QrStudioExportPatternItem(content: .symbol, point: raw, side: CGFloat(pose.side), degrees: pose.degrees, hash: cell.hash))
        }
        return items
    }

    init(context: any AccountContextProtocol, gift: QrStudioGift) {
        self.gift = gift
        self.layer.backgroundColor = gift.outer.cgColor
        self.gradientLayer.masksToBounds = true
        self.discLayer.contents = qrStudioGiftDisc(inner: gift.inner, outer: gift.outer)
        self.gradientLayer.addSublayer(self.discLayer)
        for sublayer in [self.gradientLayer, self.symbolsLayer, self.shinesLayer, self.modelsLayer] { self.layer.addSublayer(sublayer) }

        let animation = QrStudioPhasedAnimation(context: context, file: gift.model, pointSize: CGSize(width: Self.modelSide, height: Self.modelSide), placeholderColor: gift.patternColor.nsColor.withAlphaComponent(0.55))
        if animation.hasPreview { shownAt = QrStudioClock.now }
        else { animation.onFirstFrame = { [weak self] in self?.shownAt = QrStudioClock.now } }
        self.modelAnimation = animation

        if let cached = AppActions.perform(.qrStudioCachedPatternGlyph, context, gift.pattern) ?? nil {
            self.applySymbolTemplate(cached, animated: false)
        } else {
            symbolPlaceholder = qrStudioStickerPlaceholder(file: gift.pattern, size: CGSize(width: 48, height: 48), scale: 2, color: .white) { [weak self] image in
                guard let self, self.symbolImage == nil else { return }
                self.applySymbolTemplate(image, animated: false)
            }
            self.symbolDisposable.set(((AppActions.perform(.qrStudioLoadPatternGlyph, context, gift.pattern) ?? .complete()) |> deliverOnMainQueue).start(next: { [weak self] in
                self?.applySymbolTemplate($0, animated: true)
            }))
        }
    }

    deinit { self.symbolDisposable.dispose() }

    private func applySymbolTemplate(_ template: CGImage, animated: Bool) {
        self.symbolImage = qrStudioTinted(template, color: self.gift.patternColor.nsColor)
        self.shineImage = qrStudioTinted(template, color: self.gift.text.nsColor)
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

    func tick(time: Double, pan: QrStudioPan, drift: QrStudioDrift, tilt: SIMD2<Double>) {
        guard self.isVisible, self.size.width > 0.0, self.size.height > 0.0 else { return }
        let size = self.size, squeeze = QrStudioEdgeSqueeze(size: size), offset = pan.offset(at: time)
        let since = time - self.bornAt, shaderTime = time.truncatingRemainder(dividingBy: 3600.0), shaderSince = min(since, 100.0)
        let strength = QrStudioCurve.smooth(QrStudioCurve.clamp01(hypot(tilt.x, tilt.y) / 0.14))
        let bandAt = 0.5 + tilt.x * 1.6 + tilt.y * 1.2
        let spots = Self.stickers.cells(in: size, at: time, offset: offset, margin: squeeze.margin + 60.0, drift: drift, tilt: tilt).map(Self.spot)

        qrStudioNoActions {
            for node in self.symbolNodes.values { node.isUsed = false }

            for cell in Self.symbols.cells(in: size, at: time, offset: offset, margin: squeeze.margin, drift: drift, tilt: tilt) {
                guard let raw = Self.symbolPosition(for: cell, spots: spots) else { continue }
                let (point, k) = squeeze.apply(raw)
                let alpha = squeeze.alpha(k), enter = QrStudioReveal.entrance(point, center: self.revealCenter, since: since)
                guard alpha > 0.0, enter > 0.01 else { continue }
                let h = cell.hash, h2 = qrStudioFract(h * 7.31), pose = Self.symbolPose(hash: h)
                let baseSide = pose.side * Double(k) * enter
                let twinkle = pow(0.5 + 0.5 * sin(shaderTime * (0.35 + 0.55 * h2) + h * 6.283), 2.0)
                let across = Double(point.x / size.width) * 0.55 + Double(point.y / size.height) * 0.45
                let band = strength * exp(-pow((across - bandAt) / 0.11, 2.0))
                let shine = min(1.0, band + QrStudioReveal.flash(point, center: self.revealCenter, since: shaderSince))
                let scale = CGFloat(baseSide * (1.0 + 0.35 * shine + 0.1 * twinkle)) / Self.symbolSide
                let transform = qrStudioSpriteTransform(scale: scale, degrees: pose.degrees)

                let node = self.symbolNode(for: cell.key)
                node.isUsed = true
                node.layer.position = point
                node.layer.opacity = Float(alpha * (0.55 + 0.45 * twinkle) * 0.42)
                node.layer.transform = transform

                let light = shine * alpha * 0.85
                if light > 0.01 {
                    let shineLayer = self.shineLayer(for: node)
                    shineLayer.isHidden = false
                    shineLayer.position = point
                    shineLayer.opacity = Float(min(1.0, light))
                    shineLayer.transform = transform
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

            var usedKeys = Set<Int64>()
            if let shownAt = self.shownAt, let modelAnimation = self.modelAnimation {
                let appear = QrStudioCurve.clamp01((time - shownAt) / 0.4)
                for spot in spots {
                    let (point, k) = squeeze.apply(Self.modelPoint(spot, time: time))
                    let alpha = squeeze.alpha(k) * appear, enter = QrStudioReveal.entrance(point, center: self.revealCenter, since: since)
                    guard alpha > 0.0, enter > 0.01 else { continue }
                    usedKeys.insert(spot.key)
                    let modelLayer = self.modelLayers[spot.key] ?? {
                        let l = qrStudioSpriteLayer(side: Self.modelSide)
                        self.modelsLayer.addSublayer(l)
                        self.modelLayers[spot.key] = l
                        modelAnimation.attach(l, group: qrStudioPhaseGroup(hash: spot.hash))
                        return l
                    }()
                    let scale = spot.side * k * CGFloat(enter) / Self.modelSide
                    modelLayer.position = point
                    modelLayer.opacity = Float(alpha)
                    modelLayer.transform = qrStudioSpriteTransform(scale: scale, degrees: spot.angle)
                }
            }
            for (key, modelLayer) in self.modelLayers where !usedKeys.contains(key) {
                self.modelAnimation?.detach(modelLayer)
                modelLayer.removeFromSuperlayer()
                self.modelLayers.removeValue(forKey: key)
            }
        }
    }
}
