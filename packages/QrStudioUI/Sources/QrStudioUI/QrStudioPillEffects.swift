import Foundation
import Colors; import FoundationUtils
import LoomUI
import LoomApp
import TelegramTheme

final class QrStudioPillEffects {
    private static let heatLevels = 3
    private static let alphaLevels = 5
    private static let particleMargin = CGSize(width: 90.0, height: 76.0)

    let layer = qrStudioMakeRootLayer(masksToBounds: false)

    var needsNextCode: (() -> Void)?
    var clockChanged: (() -> Void)?
    var scaleChanged: (() -> Void)?

    private let burn = SimpleLayer()
    private let cutMask = LoomEffects.shapeLayer(scale: System.backingScale)
    private let tintLayer = SimpleLayer()
    private let flashLayer = SimpleLayer()
    private let inkLayer = SimpleLayer()
    private let particlesLayer = SimpleLayer()
    private let haloLayer = LoomEffects.shapeLayer(scale: System.backingScale)
    private let coreLayers = (0 ..< QrStudioPillEffects.heatLevels * QrStudioPillEffects.alphaLevels).map { _ in LoomEffects.shapeLayer(scale: System.backingScale) }

    private var state = QrStudioCodeState()
    private var pillSize: CGSize = .zero
    private(set) var scale: CGFloat = 2.0
    private var isActive = false
    private var isClosed = false
    private var shatter: QrStudioShatter?
    private var displayLink: LoomFrameLink?
    private var lastShapeTick: Double = -1.0
    private var lastSecond = 0.0
    private var labelContent: Value?

    init() {
        self.burn.masksToBounds = true
        self.burn.isHidden = true
        self.cutMask.fillColor = PlatformColor.black.cgColor
        self.burn.mask = self.cutMask
        self.tintLayer.backgroundColor = PlatformColor.white.withAlphaComponent(0.82).cgColor
        self.flashLayer.backgroundColor = PlatformColor.white.cgColor
        self.flashLayer.opacity = 0.0
        for sublayer in [self.tintLayer, self.flashLayer, self.inkLayer] { self.burn.addSublayer(sublayer) }
        self.layer.addSublayer(self.burn)
        self.particlesLayer.isHidden = true
        self.layer.addSublayer(self.particlesLayer)
        self.haloLayer.compositingFilter = "plusL"
        for sublayer in [self.haloLayer] + self.coreLayers {
            sublayer.fillColor = PlatformColor.white.cgColor
            self.particlesLayer.addSublayer(sublayer)
        }
    }

    deinit { self.displayLink?.invalidate() }

    func layout(size: CGSize, scale: CGFloat, content: Value) {
        qrStudioEnsureTopDown(self.layer)
        let changedScale = self.scale != scale
        guard changedScale || self.pillSize != size || self.labelContent != content else { return }
        self.scale = scale
        self.pillSize = size
        self.applyGeometry()
        guard case let .record(label) = content else { return }
        let image = LoomArtwork.drawing("qr.fee-ink", bundle: .module, state: label.dictionary, size: size, scale: scale, space: qrStudioSRGB)
        self.labelContent = image == nil ? nil : content
        qrStudioNoActions { self.inkLayer.contents = image }
        self.lastShapeTick = -1.0
        self.applyFrame(time: QrStudioClock.now)
        if changedScale { self.scaleChanged?() }
    }

    func update(state: QrStudioCodeState) {
        let kindChanged = self.labelContent != nil && (self.state.removeFee != state.removeFee || self.state.expires != state.expires)
        self.state = state
        guard !self.isClosed else { return }
        self.isActive = true
        if kindChanged { qrStudioFade(self.inkLayer, key: "text", label: true) }
        let time = QrStudioClock.now
        self.lastSecond = ceil(state.remaining(at: time))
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
        guard level > 0.005, self.pillSize.width > 0.0 else { return }
        self.shatter = QrStudioShatter(at: time, width: self.pillSize.width, level: level)
        self.updateDisplayLink()
    }

    private func applyGeometry() {
        let bounds = CGRect(origin: .zero, size: self.pillSize)
        qrStudioNoActions {
            for layer in [self.layer, self.burn, self.cutMask, self.tintLayer, self.flashLayer, self.inkLayer] as [LoomHostLayer] { layer.frame = bounds }
            self.layer.contentsScale = self.scale
            self.inkLayer.contentsScale = self.scale
            self.burn.cornerRadius = bounds.height * 0.5
            self.particlesLayer.frame = bounds.insetBy(dx: -Self.particleMargin.width, dy: -Self.particleMargin.height)
        }
    }

    private var needsDisplayLink: Bool {
        if let shatter = self.shatter, QrStudioClock.now - shatter.at < QrStudioShatter.duration { return true }
        return self.isActive && self.state.removeFee && self.state.expires
    }

    private func updateDisplayLink() {
        if self.needsDisplayLink {
            if self.displayLink == nil {
                self.displayLink = LoomScreenFrames.shared.link(maxFps: 60, { [weak self] _ in self?.tick() })
            }
        } else if let displayLink = self.displayLink {
            displayLink.invalidate()
            self.displayLink = nil
        }
    }

    private func tick() {
        let time = QrStudioClock.now
        if self.state.needsNextCode(at: time) { self.needsNextCode?() }
        if let shatter = self.shatter, time - shatter.at >= QrStudioShatter.duration { self.shatter = nil }
        self.applyFrame(time: time)
        self.updateDisplayLink()
    }

    private func applyFrame(time: Double) {
        let size = self.pillSize
        guard size.width > 0.0 else { return }
        qrStudioNoActions {
            let shapeTick = QrStudioBurn.isPouring(self.state, at: time) ? time : floor(time * 20.0) / 20.0
            if shapeTick != self.lastShapeTick {
                self.lastShapeTick = shapeTick
                let front = QrStudioBurn.front(self.state, width: size.width, at: shapeTick)
                let outline = QrStudioPillRust.cutOutline(front: front, rect: CGRect(origin: .zero, size: size), time: shapeTick, liquid: QrStudioBurn.liquid(self.state, at: shapeTick))
                self.cutMask.path = LoomEffects.polygonPath(outline)
                self.burn.isHidden = outline.isEmpty
            }
            self.flashLayer.opacity = Float(0.7 * QrStudioBurn.flash(self.state, at: time))
            self.burn.opacity = self.shatter.map { Float(max(0.0, 1.0 - (time - $0.at) / 0.06)) } ?? 1.0
            var particles = QrStudioPillRust.timerParticles(self.state, pill: size, at: time)
            if let shatter = self.shatter { particles.append(contentsOf: QrStudioPillRust.shatterParticles(shatter, at: time)) }
            self.drawParticles(particles)
        }
        if self.state.removeFee && self.state.expires {
            let second = ceil(self.state.remaining(at: time))
            if second != self.lastSecond {
                self.lastSecond = second
                self.clockChanged?()
            }
        }
    }

    private func drawParticles(_ particles: [QrStudioParticle]) {
        self.particlesLayer.isHidden = particles.isEmpty
        guard !particles.isEmpty else { return }
        let margin = Self.particleMargin, heatLevels = Self.heatLevels, alphaLevels = Self.alphaLevels
        var halo: [CGRect] = []
        var cores = [[CGRect]](repeating: [], count: heatLevels * alphaLevels)
        var haloAlpha = 0.0
        for p in particles {
            let rect = CGRect(x: p.x + margin.width - p.radius, y: p.y + margin.height - p.radius, width: p.radius * 2.0, height: p.radius * 2.0)
            if p.halo {
                halo.append(rect)
                haloAlpha = max(haloAlpha, p.alpha)
            } else {
                let hi = max(0, min(heatLevels - 1, Int(p.heat * Double(heatLevels))))
                let ai = max(0, min(alphaLevels - 1, Int(p.alpha * Double(alphaLevels))))
                cores[hi * alphaLevels + ai].append(rect)
            }
        }
        self.haloLayer.frame = self.particlesLayer.bounds
        self.haloLayer.path = LoomEffects.ellipsesPath(halo)
        self.haloLayer.opacity = Float(min(1.0, haloAlpha * 2.0))
        for (index, core) in self.coreLayers.enumerated() {
            core.frame = self.particlesLayer.bounds
            core.path = LoomEffects.ellipsesPath(cores[index])
            core.opacity = Float((Double(index % alphaLevels) + 0.5) / Double(alphaLevels))
        }
    }
}
