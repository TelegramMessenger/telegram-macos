import Foundation
import Colors
import InputDataUI
import SceneEffectsCore; import SceneSimulation
import Strings
import PlatformServices; import FoundationUtils
import LoomUI

public final class InteractiveDiamondView {
    public let mount: LayerMount
    public var slot: LoomLayerSlot { mount.slot }
    private var resignation: NSObjectProtocol?
    private var displayOptionsObservation: PlatformObservation?
    public enum Appearance: UInt32, CaseIterable, Sendable {
        case blue = 0
        case white = 1
        case cool = 2

        fileprivate var styleAppearance: DiamondStyle.Appearance {
            switch self {
            case .blue: return .blue
            case .white: return .white
            case .cool: return .cool
            }
        }
    }

    public enum ExpansionStyle {
        case centered
        case downward
        case wallet
    }

    public enum AnimationMode: Equatable {
        case continuous
        case lottie(loop: Bool)
    }

    public struct MotionState {
        public let rotation: CGFloat
        public let time: CFTimeInterval
        public let transferEnergy: CGFloat?
    }

    private struct Expansion {
        let start: CFTimeInterval
        let from: CGFloat
        let holding: Bool
    }

    let diamondLayer = InteractiveDiamondLayer(backgroundStars: false)
    private var isHolding = false
    public private(set) var isExpanded = false
    public var onExpansionChanged: ((Bool) -> Void)?
    public var onLanding: ((CGFloat) -> Void)?
    public var onMotionUpdated: ((MotionState?) -> Void)?
    private var landingFeedback: DispatchWorkItem?
    private var restingSize = CGSize.zero
    private var diamondWidth: CGFloat = 0.0
    private var walletScale: CGFloat = 1.0
    private var walletLeftInset: CGFloat = .greatestFiniteMagnitude
    private var metricsScale: CGFloat = 0.0
    private var expansionStyle: ExpansionStyle = .centered
    private var expandedCenter: CGPoint?
    private var refractionSource: TextureRegion?
    private var animationMode: AnimationMode = .continuous
    private var expansion: Expansion?
    private var grip: CGFloat = 0.0
    private var drag: DiamondDrag?
    private var initialZoom: Float?
    private var magnification: CGFloat = 0.0
    private var isWalletTransfer = false
    private var openingScale: CGFloat?

    public var isInteractionEnabled = true {
        didSet {
            if !self.isInteractionEnabled { self.cancelInteraction() }
        }
    }

    public var starContainer: CGRect? {
        didSet {
            if self.starContainer != oldValue {
                self.applyExpansion()
            }
        }
    }

    private func canvasSize(_ side: CGFloat) -> CGSize {
        let scaled = side * self.metricsScale
        return CGSize(width: scaled, height: scaled)
    }

    var starCanvasSize: CGSize {
        let base = self.canvasSize(240.0)
        guard let container = self.starContainer else {
            return base
        }
        let position = self.diamondLayer.position
        let width = max(base.width, 2.0 * max(position.x - container.minX, container.maxX - position.x))
        let height = max(base.height, 2.0 * max(position.y - container.minY, container.maxY - position.y))
        return CGSize(width: ceil(width), height: ceil(height))
    }

    public var isRenderingEnabled: Bool {
        get { return self.diamondLayer.isRenderingEnabled }
        set {
            if !newValue { self.cancelInteraction() }
            self.diamondLayer.isRenderingEnabled = newValue
        }
    }

    public var isPlaying: Bool {
        return self.diamondLayer.isPlaying
    }

    public func playOnce() {
        guard self.animationMode == .lottie(loop: false) else { return }
        self.diamondLayer.resetAnimation()
    }

    public init(frame frameRect: CGRect) {
        mount = Hosts.current.layerMount(diamondLayer, frame: frameRect)
        slot.onMove = { [weak self] changed in
            if changed { self?.viewDidMoveToWindow() }
        }
        mount.interaction(accepts: { [weak self] in self?.accepts($0) ?? false },
                          begin: { [weak self] in self?.beginDrag($0) ?? false },
                          move: { [weak self] in self?.moveDrag($0, ending: $1) ?? false },
                          cancel: { [weak self] in self?.cancelInteraction() },
                          zoom: { [weak self] in self?.updateMagnification(began: $0, ended: $1, delta: $2) ?? false })
        self.diamondLayer.isRenderingEnabled = false
        var style = DiamondStyle()
        style.animationMode = .continuous
        style.rotationSpeed = 2 * .pi / 26
        style.swayScale = 1
        style.backgroundStars = false
        style.mainSparkleOnRotation = true
        style.releaseTilt = 2.6
        self.diamondLayer.update(style: style)
        self.diamondLayer.onHold = { [weak self] holding in
            self?.setHolding(holding)
        }
        self.diamondLayer.onPoseUpdated = { [weak self] pose in
            guard let self else { return }
            if self.expansionStyle != .centered {
                self.applyExpansion()
            } else {
                self.updateExpansion(at: diamondFrameTime())
            }
            if let onMotionUpdated = self.onMotionUpdated {
                if let state = self.diamondLayer.animationState {
                    onMotionUpdated(MotionState(
                        rotation: CGFloat(pose.yaw),
                        time: CFTimeInterval(state.time),
                        transferEnergy: state.transferEnergy.map { CGFloat($0) }
                    ))
                } else {
                    onMotionUpdated(nil)
                }
            }
        }
        self.displayOptionsObservation = Platform.current.accessibility.observeDisplayOptions { [weak self] in self?.reduceMotionChanged() }
        resignation = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.willResignActive), object: nil, queue: .main) { [weak self] _ in
            self?.cancelInteraction()
        }
        self.reduceMotionChanged()
    }

    deinit {
        self.landingFeedback?.cancel()
        self.displayOptionsObservation?.cancel()
        if let resignation { NotificationCenter.default.removeObserver(resignation) }
    }

    private func reduceMotionChanged() {
        let reduceMotion = Platform.current.accessibility.reduceMotion
        self.diamondLayer.setReduceMotion(reduceMotion)
        if reduceMotion {
            self.expansion = nil
            self.grip = self.isHolding ? 1.0 : 0.0
            self.diamondLayer.resetGrowth()
            self.applyExpansion()
        }
    }

    private func viewDidMoveToWindow() {
        self.diamondLayer.isInHierarchy = mount.attached
        if !mount.attached { self.cancelInteraction() }
    }

    private func accepts(_ local: CGPoint) -> Bool {
        guard isInteractionEnabled, animationMode == .continuous else { return false }
        if self.expansionStyle == .wallet {
            let radius = self.restingSize.width * (30.0 * 0.9 / 96.0) * self.walletScale
            return hypot(local.x - self.diamondLayer.position.x, local.y - self.diamondLayer.position.y) <= radius
        }
        let hitSide = 64.0 * self.metricsScale
        let area = CGRect(x: mount.bounds.midX - hitSide / 2.0, y: mount.bounds.midY - hitSide / 2.0, width: hitSide, height: hitSide)
        return area.contains(local)
    }

    private func beginDrag(_ position: CGPoint) -> Bool {
        guard drag == nil else { return false }
        drag = DiamondDrag(position: position, time: diamondFrameTime())
        cancelLandingFeedback()
        diamondLayer.updateDrag(state: .began)
        return true
    }

    private func moveDrag(_ position: CGPoint, ending: Bool) -> Bool {
        let wallet = expansionStyle == .wallet
        let center = wallet ? diamondLayer.position.x : mount.bounds.midX
        guard let sample = drag?.move(to: position, time: diamondFrameTime(), ending: ending,
                                      center: diamondLayer.diamondStyle.tapToSpin ? center : nil) else { return false }
        let wasHolding = isHolding
        let releasePower = CGFloat(diamondLayer.refractionStrength)
        if ending { drag = nil }
        diamondLayer.updateDrag(state: ending ? .ended : .changed, translation: sample.translation, velocity: sample.velocity,
                                scale: wallet ? min(restingSize.width, restingSize.height) : canvasSize(220).width,
                                releaseImpulse: wallet ? nil : 3.0 * 6.5, allowsFlingBurst: wallet, tapSpinDirection: sample.tapDirection)
        if ending && wasHolding && !wallet { scheduleLandingFeedback(power: releasePower) }
        return drag != nil
    }

    func scheduleLandingFeedback(power: CGFloat) {
        self.cancelLandingFeedback()
        guard power > 0.0, self.onLanding != nil, !self.isHolding else { return }
        let landing = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.landingFeedback = nil
            guard mount.attached, self.isRenderingEnabled, self.isInteractionEnabled,
                  !self.isHolding, Platform.current.application.isActive else { return }
            self.onLanding?(min(1.0, power))
        }
        self.landingFeedback = landing
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: landing)
    }

    private func cancelLandingFeedback() {
        self.landingFeedback?.cancel()
        self.landingFeedback = nil
    }

    private func updateMagnification(began: Bool, ended: Bool, delta: CGFloat) -> Bool {
        guard self.expansionStyle == .wallet, self.isInteractionEnabled, self.animationMode == .continuous else {
            return false
        }
        if began {
            self.initialZoom = self.diamondLayer.zoom
            self.magnification = 0.0
        } else if ended {
            self.initialZoom = nil
            return true
        }
        guard let initialZoom = self.initialZoom else { return true }
        self.magnification += delta
        self.diamondLayer.zoom = initialZoom * Float(1.0 + self.magnification)
        return true
    }

    private func setHolding(_ holding: Bool) {
        guard self.isHolding != holding else { return }
        let now = diamondFrameTime()
        self.updateExpansion(at: now)
        self.isHolding = holding
        if self.expansionStyle != .centered {
            if Platform.current.accessibility.reduceMotion {
                self.diamondLayer.resetGrowth()
            }
            self.applyExpansion()
            return
        }
        if Platform.current.accessibility.reduceMotion {
            self.expansion = nil
            self.grip = holding ? 1.0 : 0.0
        } else {
            self.expansion = Expansion(start: now, from: self.grip, holding: holding)
        }
        self.applyExpansion()
    }

    private func updateExpansion(at time: CFTimeInterval) {
        guard let expansion = self.expansion else { return }
        let elapsed = max(0.0, time - expansion.start)
        if expansion.holding {
            let t = min(1.0, elapsed / 0.46)
            let u = t * t * (3.0 - 2.0 * t)
            let settle = 1.0 - exp(-5.6 * u) * (cos(6.2 * u) + 5.6 / 6.2 * sin(6.2 * u))
            self.grip = expansion.from + (1.0 - expansion.from) * CGFloat(settle)
            if t == 1.0 {
                self.grip = 1.0
                self.expansion = nil
            }
        } else {
            self.grip = expansion.from * CGFloat(exp(-4.2 * elapsed) * cos(7.0 * elapsed))
            if elapsed >= 1.96 {
                self.grip = 0.0
                self.expansion = nil
            }
        }
        self.applyExpansion()
    }

    private func applyExpansion() {
        if self.isWalletTransfer {
            self.diamondLayer.usesHighFrameRate = true
            self.diamondLayer.interactionScale = 1.0
            self.diamondLayer.refractionStrength = 0.0
            self.diamondLayer.position = CGPoint(x: mount.bounds.midX, y: mount.bounds.midY)
            self.diamondLayer.renderSize = CGSize(width: 150.0, height: 150.0)
            return
        }
        let expanded = self.isHolding || self.expansion != nil || self.diamondLayer.isGrowthAnimating
        self.diamondLayer.usesHighFrameRate = expanded || self.openingScale != nil || self.diamondLayer.hasTransferAnimation
        self.diamondLayer.interactionScale = (self.expansionStyle != .centered ? 1.0 : Float(1.0 + 2.75 * self.grip)) * Float(self.openingScale ?? 1.0)
        let style = self.diamondLayer.diamondStyle
        let refractionStrength = self.expansionStyle != .centered && style.dragGrow != 1.0
            ? (self.diamondLayer.pose.grow - 1.0) / (style.dragGrow - 1.0)
            : Float(self.grip)
        self.diamondLayer.refractionStrength = min(1.0, max(0.0, refractionStrength))
        let restingCenter = CGPoint(x: self.restingSize.width * 0.5, y: self.restingSize.height * 0.5)
        let expandedCenter = self.expandedCenter ?? restingCenter
        self.diamondLayer.position = CGPoint(
            x: restingCenter.x + (expandedCenter.x - restingCenter.x) * CGFloat(refractionStrength),
            y: restingCenter.y + (expandedCenter.y - restingCenter.y) * CGFloat(refractionStrength)
        )
        if self.expansionStyle == .wallet {
            let halfWidth = self.diamondWidth * CGFloat(self.diamondLayer.pose.grow * self.diamondLayer.zoom) * self.walletScale * 0.55
            self.diamondLayer.position.x = restingCenter.x + max(0.0, halfWidth - self.walletLeftInset)
        }
        self.updateRefractionPosition()
        if self.openingScale != nil {
            self.diamondLayer.renderSize = self.canvasSize(320.0)
        } else if self.diamondLayer.isCompletingTransfer || self.diamondLayer.hasStarBursts {
            self.diamondLayer.renderSize = self.starCanvasSize
        } else if expanded {
            self.diamondLayer.renderSize = self.canvasSize(220.0)
        } else if self.diamondLayer.hasTransferAnimation {
            self.diamondLayer.renderSize = self.canvasSize(96.0)
        } else {
            self.diamondLayer.renderSize = self.restingSize
        }
        self.diamondLayer.setNeedsUpdate()
        if self.isExpanded != expanded {
            self.isExpanded = expanded
            self.onExpansionChanged?(expanded)
        }
    }

    public func cancelInteraction() {
        self.initialZoom = nil
        self.cancelLandingFeedback()
        self.diamondLayer.cancelTapSpin()
        guard self.isHolding || self.expansion != nil || drag != nil || self.diamondLayer.isGrowthAnimating else {
            self.applyExpansion()
            return
        }
        if self.isHolding { self.diamondLayer.updateDrag(state: .cancelled) }
        drag = nil
        self.isHolding = false
        self.expansion = nil
        self.grip = 0.0
        self.diamondLayer.resetGrowth()
        self.applyExpansion()
    }


    public func updateWalletTilt(pitch: CGFloat, roll: CGFloat, scale: CGFloat, leftInset: CGFloat) {
        guard self.expansionStyle == .wallet else { return }
        self.walletScale = scale
        self.walletLeftInset = leftInset
        var style = self.diamondLayer.diamondStyle
        style.tilt = Float(-pitch * 2.8)
        style.lean = Float(roll * 2.6)
        style.widthPoints = Float(self.diamondWidth * scale)
        self.diamondLayer.update(style: style)
        self.applyExpansion()
    }

    public func updateOpeningScale(_ scale: CGFloat?) {
        guard self.openingScale != scale else { return }
        self.openingScale = scale
        self.applyExpansion()
    }

    public func spin(_ velocity: Float, decay: Float) {
        self.diamondLayer.spin(velocity, decay: decay)
    }

    public func prepareForWalletTransfer() {
        self.cancelInteraction()
        self.isWalletTransfer = true
        self.openingScale = nil
        self.isInteractionEnabled = false
        self.onExpansionChanged = nil
        self.onLanding = nil
        self.onMotionUpdated = nil
        self.updateRefractionSource(nil)
        mount.frame = CGRect(x: mount.frame.midX - 75.0, y: mount.frame.midY - 75.0, width: 150.0, height: 150.0)
        self.applyExpansion()
    }

    public func setTint(_ color: PlatformColor?, amount: CGFloat) {
        var style = self.diamondLayer.diamondStyle
        style.tint = color.map { mount.tint($0, amount: amount) } ?? .zero
        guard style != self.diamondLayer.diamondStyle else {
            return
        }
        self.diamondLayer.update(style: style)
    }

    public func updateWalletTransfer(width: CGFloat, rotationSpeed: Float, completion: Bool, isDark: Bool, appearance: Appearance = .blue) {
        self.diamondLayer.lightBackground = !isDark
        var style = self.diamondLayer.diamondStyle
        let startsCompletion = completion && !style.backgroundStars
        style.animationMode = .continuous
        style.appearance = appearance.styleAppearance
        style.widthPoints = Float(width)
        style.rotationSpeed = rotationSpeed
        style.swayScale = 2.4
        style.floatAmplitude = 0.0
        style.backgroundStars = completion
        style.steadyStars = false
        style.starZoom = 0.55
        style.starEmission = 0.3
        style.burstSize = 0.7
        style.burstFadeInDuration = 0.0
        self.diamondLayer.update(style: style, preservingMotion: true)
        if startsCompletion {
            self.spin(12.0, decay: 0.7)
            self.diamondLayer.emitStarBurst()
        }
        self.applyExpansion()
    }

    public func pushFromBelow(strength: Float = 1.0) {
        self.diamondLayer.pushFromBelow(strength: strength)
    }

    public func updateTransferState(isSending: Bool, animateCompletion: Bool) {
        self.diamondLayer.updateTransferState(isSending: isSending, animateCompletion: animateCompletion)
    }

    public func beginReceivingTransfer(at startTime: CFTimeInterval, completionDelay: Double) {
        self.diamondLayer.beginReceivingTransfer(at: startTime, completionDelay: Float(completionDelay))
    }

    public func endReceivingTransfer() {
        self.diamondLayer.endReceivingTransfer()
    }

    public func updateRefractionSource(_ source: TextureRegion?) {
        guard self.refractionSource != source else { return }
        self.refractionSource = source
        self.updateRefractionPosition()
        self.diamondLayer.setNeedsUpdate()
    }

    private func updateRefractionPosition() {
        guard var source = self.refractionSource else {
            self.diamondLayer.refractionSource = nil
            return
        }
        source.rect = source.rect.offsetBy(dx: restingSize.width * 0.5 - diamondLayer.position.x,
                                           dy: restingSize.height * 0.5 - diamondLayer.position.y)
        diamondLayer.refractionSource = source
    }

    public func update(size: CGSize, diamondWidth: CGFloat, isVisible: Bool, lightBackground: Bool, appearance: Appearance = .blue, expansionStyle: ExpansionStyle = .centered, expandedCenter: CGPoint? = nil, animationMode: AnimationMode = .continuous, animateOnAppear: Bool = false, tapToSpin: Bool = false, metricsScale: CGFloat = 1.0) {
        let returningFromFlight = self.isWalletTransfer
        self.isWalletTransfer = false
        if self.animationMode != animationMode {
            self.cancelInteraction()
            self.animationMode = animationMode
        }
        if self.expansionStyle != expansionStyle {
            self.cancelInteraction()
            self.expansionStyle = expansionStyle
        }
        let isInteractive = animationMode == .continuous
        let downward = expansionStyle == .downward
        let wallet = expansionStyle == .wallet
        self.restingSize = size
        self.diamondWidth = diamondWidth
        self.expandedCenter = expandedCenter
        self.metricsScale = metricsScale
        var style = self.diamondLayer.diamondStyle
        if returningFromFlight {
            style.rotationSpeed = 2.0 * .pi / 26.0
            let defaults = DiamondStyle()
            style.backgroundStars = false
            style.steadyStars = defaults.steadyStars
            style.starZoom = defaults.starZoom
            style.starEmission = defaults.starEmission
            style.burstSize = defaults.burstSize
            style.burstFadeInDuration = defaults.burstFadeInDuration
        }
        style.animateOnAppear = animateOnAppear
        switch animationMode {
        case .continuous:
            style.animationMode = .continuous
            style.referenceAnimationLoops = true
        case let .lottie(loop):
            style.animationMode = .reference
            style.referenceAnimationLoops = loop
        }
        style.swayScale = isInteractive ? 1.0 : 0.0
        style.floatAmplitude = isInteractive && downward ? Float(1.5 * metricsScale) : 0.0
        style.floatPeriod = 3.2
        self.diamondLayer.highlightBoost = isInteractive ? 0.4 : 0.0
        style.mainSparkleOnRotation = isInteractive
        style.widthPoints = Float(diamondWidth * (wallet ? self.walletScale : 1.0))
        style.appearance = appearance.styleAppearance
        style.widthCompensation = !wallet
        style.dragGrow = wallet ? 2.6 : (downward ? 3.0 : 1.0)
        style.growShift = downward && expandedCenter == nil ? 12.0 : 0.0
        style.growDamping = expansionStyle != .centered ? 0.62 : 0.42
        style.releaseDecay = expansionStyle != .centered ? 1.1 : 0.0
        style.releaseTilt = expansionStyle != .centered ? 0.0 : 2.6
        style.tapToSpin = isInteractive && tapToSpin
        style.starOpacity = wallet ? 0.0 : 1.0
        style.rightwardStars = wallet
        style.starReferenceSize = wallet ? 240.0 : 0.0
        if !wallet {
            style.tilt = 0.0
            style.lean = 0.0
        }
        self.diamondLayer.update(style: style)
        self.diamondLayer.lightBackground = expansionStyle == .centered && lightBackground
        self.isRenderingEnabled = isVisible
        self.applyExpansion()
    }
}
