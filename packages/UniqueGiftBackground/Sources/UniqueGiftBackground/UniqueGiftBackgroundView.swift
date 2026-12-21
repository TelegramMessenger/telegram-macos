import QuartzCore
import LoomAppKit; import FoundationUtils; import Colors
import SwiftSignalKit
import TelegramContext
@_exported import UniqueGiftRenderer

public enum UniqueGiftBackgroundStyle: Hashable {
    case item(giftCenterY: CGFloat, cornerRadius: CGFloat, patternOnly: Bool = false)
    case message(patternCenterY: CGFloat, cornerRadius: CGFloat)
    case header(patternCenterY: CGFloat)
    case profile(avatarCenter: CGPoint, avatarSize: CGFloat, defaultHeight: CGFloat, gradientCenter: CGPoint)

    func geometry(size: CGSize) -> UniqueGiftBackgroundGeometry {
        switch self {
        case let .item(giftCenterY, cornerRadius, patternOnly):
            return .item(size: size, giftCenterY: giftCenterY, cornerRadius: cornerRadius, patternOnly: patternOnly)
        case let .message(patternCenterY, cornerRadius):
            return .message(size: size, patternCenterY: patternCenterY, cornerRadius: cornerRadius)
        case let .header(patternCenterY):
            return .header(size: size, patternCenterY: patternCenterY)
        case let .profile(avatarCenter, avatarSize, defaultHeight, gradientCenter):
            return .profile(size: size, avatarCenter: avatarCenter, avatarSize: avatarSize, defaultHeight: defaultHeight, gradientCenter: gradientCenter)
        }
    }
}

public final class UniqueGiftBackgroundLayer {
    private final class Layout: NSObject, CALayoutManager {
        weak var owner: UniqueGiftBackgroundLayer?

        func layoutSublayers(of layer: CALayer) {
            owner?.updateLiveLayers()
        }
    }

    public let layer: CALayer = SimpleLayer()

    private let layout = Layout()
    private var content: UniqueGiftBackgroundContent?
    private var backgroundStyle: UniqueGiftBackgroundStyle?
    private var glyph: UniqueGiftGlyph?
    private let glyphDisposable = MetaDisposable()
    private var gradientLayer: CAGradientLayer?
    private var patternTintLayer: CAGradientLayer?
    private var patternItemLayers: [CALayer] = []

    public var patternTransitionFraction: CGFloat = 0.0 {
        didSet {
            if self.patternTransitionFraction != oldValue {
                self.updateLiveLayers()
            }
        }
    }

    public init() {
        layout.owner = self
        layer.layoutManager = layout
    }

    deinit {
        self.glyphDisposable.dispose()
    }

    public var contentsScale: CGFloat {
        get { layer.contentsScale }
        set { layer.contentsScale = newValue }
    }

    private var bounds: CGRect { layer.bounds }

    public func update(context: any AccountContextProtocol, content: UniqueGiftBackgroundContent?, style: UniqueGiftBackgroundStyle) {
        let patternChanged = content?.pattern?.fileId != self.content?.pattern?.fileId
        if patternChanged {
            self.glyph = nil
            self.glyphDisposable.set(nil)
        }
        self.content = content
        self.backgroundStyle = style
        layer.masksToBounds = true
        layer.backgroundColor = content.map { UniqueGiftBackgroundRenderer.color($0.colors.edge) }
        if patternChanged, let pattern = content?.pattern {
            self.loadGlyph(context: context, pattern: pattern)
        }
        self.updateLiveLayers()
    }

    private func loadGlyph(context: any AccountContextProtocol, pattern: UniqueGiftBackgroundContent.Pattern) {
        if let glyph = UniqueGiftPatternGlyphs.shared.cachedGlyph(fileId: pattern.fileId) {
            self.glyph = glyph
            return
        }
        self.glyphDisposable.set((UniqueGiftPatternGlyphs.shared.glyph(context: context, pattern: pattern) |> deliverOnMainQueue).start(next: { [weak self] glyph in
            guard let self = self, self.content?.pattern?.fileId == pattern.fileId else {
                return
            }
            self.glyph = glyph
            self.updateLiveLayers()
        }))
    }

    private func updateLiveLayers() {
        guard let backgroundStyle = self.backgroundStyle, let content = self.content, self.bounds.width > 0.0, self.bounds.height > 0.0 else {
            self.gradientLayer?.removeFromSuperlayer()
            self.gradientLayer = nil
            self.removePatternLayers()
            return
        }
        let geometry = backgroundStyle.geometry(size: self.bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let gradientLayer: CAGradientLayer
        if let current = self.gradientLayer {
            gradientLayer = current
        } else {
            gradientLayer = CAGradientLayer()
            gradientLayer.type = .radial
            layer.insertSublayer(gradientLayer, at: 0)
            self.gradientLayer = gradientLayer
        }
        let gradientFrame = geometry.gradientFrame
        let ellipse = geometry.gradientEllipse
        gradientLayer.frame = gradientFrame
        gradientLayer.colors = [
            UniqueGiftBackgroundRenderer.color(content.colors.center),
            UniqueGiftBackgroundRenderer.color(content.colors.edge)
        ]
        let start = CGPoint(x: (ellipse.center.x - gradientFrame.minX) / max(gradientFrame.width, 1.0), y: (ellipse.center.y - gradientFrame.minY) / max(gradientFrame.height, 1.0))
        if gradientLayer.contentsAreFlipped() {
            gradientLayer.startPoint = start
            gradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        } else {
            gradientLayer.startPoint = CGPoint(x: start.x, y: 1.0 - start.y)
            gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.0)
        }
        if let glyph = self.glyph {
            self.updatePatternLayers(geometry: geometry, content: content, glyph: glyph)
        }
        CATransaction.commit()
        if self.glyph == nil {
            self.removePatternLayers()
        }
    }

    private func removePatternLayers() {
        self.patternTintLayer?.removeFromSuperlayer()
        self.patternTintLayer = nil
        self.patternItemLayers.removeAll()
    }

    private func updatePatternLayers(geometry: UniqueGiftBackgroundGeometry, content: UniqueGiftBackgroundContent, glyph: UniqueGiftGlyph) {
        let tintLayer: CAGradientLayer
        if let current = self.patternTintLayer {
            tintLayer = current
        } else {
            tintLayer = CAGradientLayer()
            tintLayer.type = .radial
            tintLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
            tintLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
            tintLayer.mask = CALayer()
            layer.addSublayer(tintLayer)
            self.patternTintLayer = tintLayer
        }
        let tintFrame = geometry.patternTintFrame
        tintLayer.frame = tintFrame
        tintLayer.colors = [
            UniqueGiftBackgroundRenderer.color(content.colors.pattern, alpha: UniqueGiftBackgroundGeometry.patternTintAlpha),
            UniqueGiftBackgroundRenderer.color(content.colors.pattern, alpha: 0.0)
        ]
        guard let mask = tintLayer.mask else { return }
        mask.frame = tintLayer.bounds
        let items = geometry.patternItems(transitionFraction: self.patternTransitionFraction)
        while self.patternItemLayers.count < items.count {
            let itemLayer = CALayer()
            mask.addSublayer(itemLayer)
            self.patternItemLayers.append(itemLayer)
        }
        for (index, item) in items.enumerated() {
            let itemLayer = self.patternItemLayers[index]
            itemLayer.contents = glyph.template
            itemLayer.frame = item.frame.offsetBy(dx: -tintFrame.minX, dy: -tintFrame.minY)
            itemLayer.opacity = Float(UniqueGiftBackgroundGeometry.patternGlyphAlpha * item.alpha)
        }
    }
}
