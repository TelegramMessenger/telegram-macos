import Foundation
import SwiftSignalKit
import AppKit
import ColorPalette

public final class BackgroundGradientView : View {
    private static let interpolationStops: Int = 9

    public var values:(top: NSColor?, bottom: NSColor?, rotation: Int32?)? {
        didSet {
            updateColors()
            updatePoints()
        }
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        noWayToRemoveFromSuperview = true
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func makeBackingLayer() -> CALayer {
        return CAGradientLayer()
    }

    override public var isFlipped: Bool {
        return false
    }

    override public func layout() {
        super.layout()
        updatePoints()
    }

    private var gradientLayer: CAGradientLayer? {
        return self.layer as? CAGradientLayer
    }

    private func updateColors() {
        guard let gradientLayer = self.gradientLayer else {
            return
        }
        let colors = [values?.bottom, values?.top].compactMap { $0?.cgColor }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        guard let first = colors.first, let last = colors.last else {
            gradientLayer.colors = nil
            gradientLayer.locations = nil
            return
        }
        let space = CGColorSpaceCreateDeviceRGB()
        guard let from = first.converted(to: space, intent: .defaultIntent, options: nil)?.components, from.count == 4,
              let to = last.converted(to: space, intent: .defaultIntent, options: nil)?.components, to.count == 4 else {
            gradientLayer.colors = [first, last]
            gradientLayer.locations = nil
            return
        }
        let count = BackgroundGradientView.interpolationStops
        var stops: [CGColor] = []
        var locations: [NSNumber] = []
        for index in 0 ..< count {
            let fraction = CGFloat(index) / CGFloat(count - 1)
            var components = (0 ..< 4).map { from[$0] + (to[$0] - from[$0]) * fraction }
            if let color = CGColor(colorSpace: space, components: &components) {
                stops.append(color)
                locations.append(NSNumber(value: Double(fraction)))
            }
        }
        if stops.count == count {
            gradientLayer.colors = stops
            gradientLayer.locations = locations
        } else {
            gradientLayer.colors = [first, last]
            gradientLayer.locations = nil
        }
    }

    private func updatePoints() {
        guard let gradientLayer = self.gradientLayer else {
            return
        }
        let size = self.bounds.size
        guard size.width > 0, size.height > 0 else {
            return
        }
        let angle = CGFloat(values?.rotation ?? 0) * CGFloat.pi / 180.0
        let x = size.width * sin(angle) / size.height
        let y = cos(angle)
        let length = x * x + y * y
        let dx = x / length / 2.0
        let dy = y / length / 2.0
        let start = CGPoint(x: 0.5 - dx, y: 0.5 - dy)
        let end = CGPoint(x: 0.5 + dx, y: 0.5 + dy)
        if gradientLayer.startPoint == start, gradientLayer.endPoint == end {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.startPoint = start
        gradientLayer.endPoint = end
        CATransaction.commit()
    }
}


open class BackgroundView: View {

    private var slotsMetadata: SVG_SlotsMetadata? = nil
    private var slotOverlays: [NSView] = []

    private var isTiled: Bool = false
    private var tileImageSize: CGSize = .zero

    private func setSlotsMetadata(_ metadata: SVG_SlotsMetadata?) {
        // Remove old overlays
        for v in slotOverlays { v.removeFromSuperview() }
        slotOverlays.removeAll()

        slotsMetadata = metadata
        guard metadata != nil else { return }

        // We don't know tile count yet; update will allocate exactly what it needs.
        updateSlotOverlaysLayout(size: bounds.size)
    }

    private func updateSlotOverlaysLayout(size: NSSize) {
        guard let md = slotsMetadata else { return }

        // ---- compute tile rects (same as your logic) ----
        let host = CGRect(origin: .zero, size: CGSize(width: size.width, height: max(500, size.height)))
        var tileRects: [CGRect] = []

        if isTiled, tileImageSize.width > 0, tileImageSize.height > 0 {
            let sf = min(host.width / tileImageSize.width, host.height / tileImageSize.height)
            let tileW = tileImageSize.width * sf
            let tileH = tileImageSize.height * sf

            if tileW < host.width {
                var x: CGFloat = 0
                let y = host.minY + (host.height - tileH) * 0.5
                while x < host.width {
                    tileRects.append(CGRect(x: x, y: y, width: tileW, height: tileH))
                    x += tileW
                }
            } else {
                let sfFill = max(host.width / tileImageSize.width, host.height / tileImageSize.height)
                let w = tileImageSize.width * sfFill
                let h = tileImageSize.height * sfFill
                tileRects = [CGRect(x: host.minX + (host.width - w) * 0.5,
                                    y: host.minY + (host.height - h) * 0.5,
                                    width: w, height: h)]
            }
        } else {
            tileRects = [imageView.frame]
        }

        // ---- only draw the neatSpot slot, one overlay per tile ----
        guard md.slots.count > 0 else {
            slotOverlays.forEach { $0.isHidden = true }
            return
        }
        let neat = max(0, min(md.neatSpot, md.slots.count - 1))
        let slot = md.slots[neat]

        // Ensure exactly tileRects.count overlays exist
        let needed = tileRects.count


        let src = md.imageSize.cgSize
        var spotRects: [NSRect] = []
        for tile in tileRects {

            let s = tile.width / src.width // tiles are uniform-scaled
            let r = slot.pixel.cgRect

            let x = floor(tile.minX + r.minX * s)
            let y = floor(tile.minY + (tile.height - (r.minY + r.height) * s) + 6)
            let w = floor(r.width  * s)
            let h = floor(r.height * s)

            spotRects.append(CGRect(x: x, y: y, width: w, height: h).insetBy(dx: -4, dy: -4))
        }

        if slotOverlays.count > needed {
            for _ in needed..<slotOverlays.count { slotOverlays.removeLast().removeFromSuperview() }
        } else if slotOverlays.count < needed {
            for _ in slotOverlays.count..<needed {
                let rect = spotRects[slotOverlays.count]
                let v = NSView(frame: rect)
                addSubview(v)
                slotOverlays.append(v)
            }
        }
        for (i, slot) in slotOverlays.enumerated() {
            slot.frame = spotRects[i]
        }
    }


    private final class TileControl {
        private var superlayer: CALayer?
        private let main: CALayer
        private var tile: NSImage? = nil
        private var shouldTile: Bool = false
        private var tileLayers:[CALayer] = []

        init(main: CALayer) {
            self.main = main
            tileLayers.append(main)
        }

        func set(superlayer: CALayer?, tile: NSImage?, shouldTile: Bool) {
            self.superlayer = superlayer
            self.shouldTile = shouldTile
            self.tile = tile
        }

        var validLayout: CGRect? = nil

        func update(frame: NSRect, transition: ContainedViewLayoutTransition) {


            var rects:[CGRect] = []
            var frame = frame
            frame.size.height = max(500, frame.height)

            if let superlayer = superlayer {
                if let tile = tile {
                    let size = tile.size
                    let tileSize = size.aspectFitted(frame.size)
                    if shouldTile {
                        if tileSize.width < frame.width {
                            while rects.reduce(CGFloat(0), { $0 + $1.width }) < frame.width {
                                let width = rects.reduce(CGFloat(0), { $0 + $1.width })
                                rects.append(CGRect(origin: .init(x: width, y: (frame.height - tileSize.height) / 2), size: tileSize))
                            }
                        } else {
                            rects.append(frame.focus(size.aspectFilled(frame.size)))
                        }
                    } else {
                        rects.append(frame.focus(size.aspectFilled(frame.size)))
                    }

                    while self.tileLayers.count > rects.count {
                        self.tileLayers.removeLast().removeFromSuperlayer()
                    }
                    while self.tileLayers.count < rects.count {
                        let layer = SimpleLayer()
//                        layer.disableActions()
                        self.tileLayers.append(layer)
                    }

                    for (i, layer) in tileLayers.enumerated() {
                        layer.compositingFilter = main.compositingFilter
                        layer.backgroundColor = main.backgroundColor
                        layer.contents = main.contents
                        layer.opacity = main.opacity
//                        layer.contentsGravity = .resize

                        transition.updateFrame(layer: layer, frame: rects[i])
                        superlayer.addSublayer(layer)
                    }
                } else {
                    while tileLayers.count > 1 {
                        tileLayers.removeLast().removeFromSuperlayer()
                    }
                    superlayer.addSublayer(main)
                    transition.updateFrame(layer: main, frame: frame)
                }
            } else {
                while tileLayers.count > 1 {
                    tileLayers.removeLast().removeFromSuperlayer()
                }
                main.removeFromSuperlayer()
            }
        }
    }



    deinit {
    }

    private let imageView: SimpleLayer = SimpleLayer()
    private var backgroundView: NSView?

    public var useSharedAnimationPhase: Bool = true
    public var checkDarkPattern: Bool = true

    private let container: View = View()

    private var tileControl: TileControl

    public required init(frame frameRect: NSRect) {
        tileControl = TileControl(main: imageView)
        super.init(frame: frameRect)
//        imageView.disableActions()
        imageView.frame = frameRect.size.bounds
//        container.addSubview(imageView)
        autoresizesSubviews = false
        imageView.contentsGravity = .resize
        self.addSubview(container)
    }

    open override func change(size: NSSize, animated: Bool, _ save: Bool = true, removeOnCompletion: Bool = true, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = CAMediaTimingFunctionName.easeOut, completion: ((Bool) -> Void)? = nil) {
        super.change(size: size, animated: animated, save, removeOnCompletion: removeOnCompletion, duration: duration, timingFunction: timingFunction, completion: completion)

    }

    override init() {
        fatalError("not supported")
    }

    open override func layout() {
        super.layout()
        _customHandler?.layout?(self)
        self.updateLayout(size: frame.size, transition: .immediate)
    }

    public func doAction() {
        if let backgroundView = backgroundView as? AnimatedGradientBackgroundView {
            backgroundView.animateEvent(transition: .animated(duration: 0.5, curve: .spring))
        }
    }

    open override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
    }

    open override var isFlipped: Bool {
        return true
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open var backgroundMode:TableBackgroundMode = .plain {
        didSet {
            if oldValue != backgroundMode {
//                CATransaction.begin()
//                CATransaction.setDisableActions(true)
                tileControl.validLayout = nil
                var backgroundView: NSView? = nil
                switch backgroundMode {
                case let .background(image, intensity, colors, rotation, metadata):
                    imageView.backgroundColor = .clear
                    imageView.contents = image
                    let colors = colors?.map { $0.withAlphaComponent(1) }

                    var shouldTile = false
                    if let colors = colors, !colors.isEmpty {

                        shouldTile = colors.count > 1
                        let intense = Float((abs(intensity ?? 50))) / 100.0

                        let invertPattern = presentation.colors.isDark && checkDarkPattern || colors.count == 1
                        if invertPattern {
                            self.imageView.compositingFilter = nil
                            imageView.opacity = 1.0
                        } else {
                            self.imageView.compositingFilter = "softLightBlendMode"
                            imageView.opacity = intense
                        }

                        if colors.count > 2 {
                            if let bg = self.backgroundView as? AnimatedGradientBackgroundView {
                                backgroundView = bg
                                bg.updateColors(colors: colors)
                            } else {
                                backgroundView = AnimatedGradientBackgroundView(colors: colors, useSharedAnimationPhase: useSharedAnimationPhase)
                                backgroundView?.frame = bounds
                            }
                        } else {
                            if let bg = self.backgroundView as? BackgroundGradientView {
                                backgroundView = bg
                            } else {
                                let bg = BackgroundGradientView(frame: bounds)
                                backgroundView = bg
                            }
                            (backgroundView as? BackgroundGradientView)?.values = (top: colors.first, bottom: colors.last, rotation: rotation)
                        }
                    } else {
                        imageView.opacity = 1
                        imageView.compositingFilter = nil
                    }
                    if let bg = backgroundView as? AnimatedGradientBackgroundView {
                        tileControl.set(superlayer: bg.contentView.layer, tile: image, shouldTile: shouldTile)
                    } else if let bg = backgroundView as? BackgroundGradientView {
                        tileControl.set(superlayer: bg.layer, tile: image, shouldTile: shouldTile)
                    } else {
                        tileControl.set(superlayer: container.layer, tile: image, shouldTile: shouldTile)
                    }
                    self.isTiled = shouldTile
                    self.tileImageSize = image.size

                    setSlotsMetadata(metadata)
                case let .color(color):
                    imageView.backgroundColor = color.withAlphaComponent(1.0).cgColor
                    imageView.compositingFilter = nil
                    imageView.contents = nil
                    imageView.opacity = 1
                    tileControl.set(superlayer: container.layer!, tile: nil, shouldTile: false)
                    setSlotsMetadata(nil)
                case let .gradient(colors, rotation):
                    let colors = colors.map { $0.withAlphaComponent(1) }
                    imageView.contents = nil
                    imageView.backgroundColor = .clear
                    imageView.opacity = 1
                    imageView.compositingFilter = nil
                    imageView.removeFromSuperlayer()
                    tileControl.set(superlayer: nil, tile: nil, shouldTile: false)
                    if colors.count > 2 {
                        if let bg = self.backgroundView as? AnimatedGradientBackgroundView {
                            backgroundView = bg
                            bg.updateColors(colors: colors)
                        } else {
                            backgroundView = AnimatedGradientBackgroundView(colors: colors, useSharedAnimationPhase: useSharedAnimationPhase)
                            backgroundView?.frame = bounds
                        }
                    } else {
                        if let bg = self.backgroundView as? BackgroundGradientView {
                            backgroundView = bg
                        } else {
                            let bg = BackgroundGradientView(frame: bounds)
                            backgroundView = bg
                        }
                        (backgroundView as? BackgroundGradientView)?.values = (top: colors.first, bottom: colors.last, rotation: rotation)
                    }
                    setSlotsMetadata(nil)
                default:
                    imageView.backgroundColor = presentation.colors.background.cgColor
                    imageView.contents = nil
                    imageView.compositingFilter = nil
                    imageView.opacity = 1
                    imageView.removeFromSuperlayer()
                    tileControl.set(superlayer: nil, tile: nil, shouldTile: false)
                    setSlotsMetadata(nil)
                }

                tileControl.update(frame: bounds, transition: .immediate)

                if let backgroundView = backgroundView {
                    self.backgroundView?.removeFromSuperview()
                    self.backgroundView = backgroundView
                    container.addSubview(backgroundView)
                } else {
                    self.backgroundView?.removeFromSuperview()
                    self.backgroundView = nil
                }
            }
//            CATransaction.commit()
        }
    }

    open func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(layer: imageView, frame: size.bounds)
        transition.updateFrame(view: container, frame: size.bounds)
        tileControl.update(frame: size.bounds, transition: transition)
        if let backgroundView = backgroundView {
            transition.updateFrame(view: backgroundView, frame: size.bounds)
            if let backgroundView = backgroundView as? AnimatedGradientBackgroundView {
                backgroundView.updateLayout(size: size, transition: transition)
            }
        }
        updateSlotOverlaysLayout(size: size)
    }

    open override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        // .plain bakes presentation.colors.background into imageView at the
        // moment `backgroundMode` was set; re-resolve so a dark/light flip
        // doesn't leave a stale color behind. Other modes carry their own
        // pre-resolved image/gradient and don't need a refresh here.
        switch backgroundMode {
        case .plain:
            imageView.backgroundColor = presentation.colors.background.cgColor
        default:
            break
        }
    }
    public private(set) var isCopy: Bool = false
    override open func copy() -> Any {
        let view = BackgroundView(frame: self.frame)
        view.isCopy = true
        view.backgroundMode = self.backgroundMode
        view.useSharedAnimationPhase = true
        view.updateLayout(size: view.frame.size, transition: .immediate)
        return view
    }

    open func copy(_ backgroundMode: TableBackgroundMode?) -> BackgroundView {
        let view = BackgroundView(frame: self.frame)
        view.isCopy = true
        view.backgroundMode = backgroundMode ?? self.backgroundMode
        view.useSharedAnimationPhase = true
        view.updateLayout(size: view.frame.size, transition: .immediate)
        return view
    }
}
