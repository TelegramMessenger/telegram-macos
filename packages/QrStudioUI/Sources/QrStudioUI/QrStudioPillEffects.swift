import Foundation
import Cocoa
import QuartzCore
import TGUIKit

private final class QrStudioPillInkLayer: CALayer {
    var label: QrStudioPillLabel?
    var labelColor: CGColor = NSColor.white.cgColor

    override init() {
        super.init()
        self.needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func action(forKey event: String) -> CAAction? {
        return NSNull()
    }

    override func draw(in context: CGContext) {
        let bounds = self.bounds
        guard bounds.width > 0.0, bounds.height > 0.0 else {
            return
        }
        context.saveGState()
        if !self.contentsAreFlipped() {
            context.translateBy(x: 0.0, y: bounds.height)
            context.scaleBy(x: 1.0, y: -1.0)
        }
        self.label?.draw(in: context, color: self.labelColor)
        context.restoreGState()
    }
}

final class QrStudioPillEffects {
    private static let heatLevels = 3
    private static let alphaLevels = 5
    private static let particleMargin = CGSize(width: 90.0, height: 76.0)

    let layer: CALayer = {
        let root = CALayer()
        root.masksToBounds = false
        root.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        return root
    }()

    var needsNextCode: (() -> Void)?
    var clockChanged: (() -> Void)?
    var scaleChanged: (() -> Void)?

    private let burn = SimpleLayer()
    private let cutMask = SimpleShapeLayer()
    private let tintLayer = SimpleLayer()
    private let flashLayer = SimpleLayer()
    private let inkLayer = QrStudioPillInkLayer()
    private let particlesLayer = SimpleLayer()
    private let haloLayer = SimpleShapeLayer()
    private var coreLayers: [SimpleShapeLayer] = []

    private var state = QrStudioCodeState()
    private var ink = QrStudioColor(0.5, 0.5, 0.5)
    private var isLight = false
    private var pillWidth: CGFloat = 0.0
    private(set) var scale: CGFloat = 2.0
    private var isActive = false
    private var isClosed = false
    private var shatter: QrStudioShatter?
    private var displayLink: SharedDisplayLinkDriver.Link?
    private var lastShapeTick: Double = -1.0
    private var lastClock = ""
    private var lastKind: [Bool] = []

    init() {
        self.burn.masksToBounds = true
        self.burn.isHidden = true
        self.cutMask.fillColor = NSColor.black.cgColor
        self.burn.mask = self.cutMask
        self.flashLayer.backgroundColor = NSColor.white.cgColor
        self.flashLayer.opacity = 0.0
        self.burn.addSublayer(self.tintLayer)
        self.burn.addSublayer(self.flashLayer)
        self.burn.addSublayer(self.inkLayer)
        self.layer.addSublayer(self.burn)
        self.particlesLayer.isHidden = true
        self.layer.addSublayer(self.particlesLayer)
        self.haloLayer.compositingFilter = "plusL"
        self.particlesLayer.addSublayer(self.haloLayer)
        for _ in 0 ..< QrStudioPillEffects.heatLevels * QrStudioPillEffects.alphaLevels {
            let core = SimpleShapeLayer()
            self.particlesLayer.addSublayer(core)
            self.coreLayers.append(core)
        }
    }

    deinit {
        self.displayLink?.invalidate()
    }

    func attach(to parent: CALayer) {
        if self.layer.superlayer !== parent {
            self.layer.removeFromSuperlayer()
            parent.addSublayer(self.layer)
        }
    }

    func layout(scale: CGFloat) {
        if !self.layer.contentsAreFlipped() {
            self.layer.isGeometryFlipped = !self.layer.isGeometryFlipped
        }
        if self.scale != scale {
            self.scale = scale
            self.applyGeometry()
            self.inkLayer.setNeedsDisplay()
            self.lastShapeTick = -1.0
            self.applyFrame(time: QrStudioClock.now)
            self.scaleChanged?()
        }
    }

    func update(state: QrStudioCodeState, ink: QrStudioColor, isLight: Bool, label: QrStudioPillLabel) {
        self.state = state
        self.ink = ink
        self.isLight = isLight
        self.pillWidth = label.width
        guard !self.isClosed else {
            return
        }
        self.isActive = true
        let labelColor = (isLight ? QrStudioColor(1.0, 1.0, 1.0) : ink).nsColor.cgColor
        let tint = (isLight ? ink.nsColor.withAlphaComponent(0.85) : QrStudioColor(1.0, 1.0, 1.0).nsColor.withAlphaComponent(0.82)).cgColor
        let kind = [label.content.slashed, state.expires]
        let kindChanged = !self.lastKind.isEmpty && self.lastKind != kind
        self.lastKind = kind
        let labelChanged = self.inkLayer.label?.content != label.content || !CFEqual(self.inkLayer.labelColor, labelColor)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.tintLayer.backgroundColor = tint
        if labelChanged {
            self.inkLayer.label = label
            self.inkLayer.labelColor = labelColor
            self.inkLayer.setNeedsDisplay()
        }
        CATransaction.commit()
        if kindChanged {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            self.inkLayer.add(fade, forKey: "text")
        }
        let time = QrStudioClock.now
        self.lastClock = state.removeFee && state.expires ? QrStudioBurn.clock(state.remaining(at: time)) : ""
        self.applyGeometry()
        self.lastShapeTick = -1.0
        self.applyFrame(time: time)
        self.updateDisplayLink()
    }

    func close() {
        self.isClosed = true
        self.deactivate()
    }

    func deactivate() {
        self.isActive = false
        self.shatter = nil
        self.burn.isHidden = true
        self.particlesLayer.isHidden = true
        self.updateDisplayLink()
    }

    func startShatter(at time: Double, level: Double) {
        guard level > 0.005, self.pillWidth > 0.0 else {
            return
        }
        self.shatter = QrStudioShatter(at: time, width: self.pillWidth, level: level)
        self.updateDisplayLink()
    }

    private func applyGeometry() {
        let bounds = CGRect(origin: CGPoint(), size: CGSize(width: self.pillWidth, height: QrStudioPillLabel.height))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.layer.frame = bounds
        self.layer.contentsScale = self.scale
        self.burn.frame = bounds
        self.burn.cornerRadius = bounds.height * 0.5
        self.cutMask.frame = bounds
        self.tintLayer.frame = bounds
        self.flashLayer.frame = bounds
        self.inkLayer.frame = bounds
        self.inkLayer.contentsScale = self.scale
        let margin = QrStudioPillEffects.particleMargin
        self.particlesLayer.frame = bounds.insetBy(dx: -margin.width, dy: -margin.height)
        CATransaction.commit()
    }

    private var needsDisplayLink: Bool {
        if let shatter = self.shatter, QrStudioClock.now - shatter.at < QrStudioShatter.duration {
            return true
        }
        return self.isActive && self.state.removeFee && self.state.expires
    }

    private func updateDisplayLink() {
        if self.needsDisplayLink {
            if self.displayLink == nil {
                self.displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .fps(60), { [weak self] _ in
                    self?.tick()
                })
            }
        } else if let displayLink = self.displayLink {
            displayLink.invalidate()
            self.displayLink = nil
        }
    }

    private func tick() {
        let time = QrStudioClock.now
        if self.state.needsNextCode(at: time) {
            self.needsNextCode?()
        }
        if let shatter = self.shatter, time - shatter.at >= QrStudioShatter.duration {
            self.shatter = nil
        }
        self.applyFrame(time: time)
        self.updateDisplayLink()
    }

    private func applyFrame(time: Double) {
        let size = CGSize(width: self.pillWidth, height: QrStudioPillLabel.height)
        guard size.width > 0.0 else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let rect = CGRect(origin: CGPoint(), size: size)
        let pouring = QrStudioBurn.isPouring(self.state, at: time)
        let shapeTick = pouring ? time : floor(time * 20.0) / 20.0
        if shapeTick != self.lastShapeTick {
            self.lastShapeTick = shapeTick
            let front = QrStudioBurn.front(self.state, width: size.width, at: shapeTick)
            let path = QrStudioBurn.cutPath(front: front, rect: rect, time: shapeTick, liquid: QrStudioBurn.liquid(self.state, at: shapeTick))
            self.cutMask.path = path
            self.burn.isHidden = path == nil
        }
        self.flashLayer.opacity = Float(0.7 * QrStudioBurn.flash(self.state, at: time))

        if let shatter = self.shatter {
            let since = time - shatter.at
            self.burn.opacity = Float(max(0.0, 1.0 - since / 0.06))
        } else {
            self.burn.opacity = 1.0
        }

        var particles = QrStudioBurn.timerParticles(self.state, pill: size, at: time)
        if let shatter = self.shatter {
            particles.append(contentsOf: QrStudioBurn.shatterParticles(shatter, at: time))
        }
        self.drawParticles(particles)

        CATransaction.commit()

        if self.state.removeFee && self.state.expires {
            let clock = QrStudioBurn.clock(self.state.remaining(at: time))
            if clock != self.lastClock {
                self.lastClock = clock
                self.clockChanged?()
            }
        }
    }

    private func drawParticles(_ particles: [QrStudioParticle]) {
        self.particlesLayer.isHidden = particles.isEmpty
        guard !particles.isEmpty else {
            return
        }
        let margin = QrStudioPillEffects.particleMargin
        let heatLevels = QrStudioPillEffects.heatLevels
        let alphaLevels = QrStudioPillEffects.alphaLevels
        let halo = CGMutablePath()
        var cores: [CGMutablePath] = []
        for _ in 0 ..< heatLevels * alphaLevels {
            cores.append(CGMutablePath())
        }
        var haloAlpha = 0.0
        for particle in particles {
            let rect = CGRect(x: particle.x + margin.width - particle.radius, y: particle.y + margin.height - particle.radius, width: particle.radius * 2.0, height: particle.radius * 2.0)
            if particle.halo {
                halo.addEllipse(in: rect)
                haloAlpha = max(haloAlpha, particle.alpha)
            } else {
                let heatIndex = max(0, min(heatLevels - 1, Int(particle.heat * Double(heatLevels))))
                let alphaIndex = max(0, min(alphaLevels - 1, Int(particle.alpha * Double(alphaLevels))))
                cores[heatIndex * alphaLevels + alphaIndex].addEllipse(in: rect)
            }
        }
        let hot = self.isLight ? self.ink.pastel : QrStudioColor(1.0, 1.0, 1.0)
        let ash = self.isLight ? self.ink : QrStudioColor(1.0, 1.0, 1.0)
        self.haloLayer.frame = self.particlesLayer.bounds
        self.haloLayer.path = halo
        self.haloLayer.fillColor = hot.cgColor
        self.haloLayer.opacity = Float(min(1.0, haloAlpha * 2.0))
        self.haloLayer.compositingFilter = self.isLight ? nil : "plusL"
        for heatIndex in 0 ..< heatLevels {
            let heat = (Double(heatIndex) + 0.5) / Double(heatLevels)
            let tone = QrStudioColor.mix(ash, hot, CGFloat(heat))
            for alphaIndex in 0 ..< alphaLevels {
                let core = self.coreLayers[heatIndex * alphaLevels + alphaIndex]
                core.frame = self.particlesLayer.bounds
                core.path = cores[heatIndex * alphaLevels + alphaIndex]
                core.fillColor = tone.cgColor
                core.opacity = Float((Double(alphaIndex) + 0.5) / Double(alphaLevels))
            }
        }
    }
}
