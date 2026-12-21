import Cocoa
import QuartzCore
import Metal
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import LoomAppKit; import FoundationUtils
import PlatformServices

func presentLockdownActionConfirmation(for window: Window, title: String, information: String, action: String, completion: @escaping (Bool) -> Void) {
    LockdownDialogsLoomScreens.ensureRegistered()
    let screen = LockdownConfirmationSession.makeConfiguration(title: title, information: information, action: action, completion: completion)
    guard let environment = InputDataUIHooks.shared.loomEnvironment(theme),
          let controller = LoomScreens.modal("alerts.lockdown_confirm", environment: environment, native: ["screen": screen]) else {
        screen.onClose?()
        return
    }
    LoomScreens.present(controller, for: window, style: .alert)
}

final class LockdownConfirmationSession {
    static let warningData = Bundle.module.url(forResource: "LockdownWarning", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    let slider = ConfirmationSlider()
    weak var modal: LoomScreenModal?
    weak var screen: LoomScreenController?
    private var cancelDestruction: (() -> Void)?
    private var completion: ((Bool) -> Void)?

    init(completion: @escaping (Bool) -> Void) {
        self.completion = completion
        slider.hostView = { [weak self] in self?.screen?.loomView }
    }

    deinit {
        cancelDestruction?()
        completion?(false)
    }

    func focus() {
        guard let view = screen?.loomView else { return }
        if let window = view.window, window.firstResponder !== view { window.makeFirstResponder(view) }
        _ = view.handle("sliderRing", [.bool(Platform.current.input.nativeEvent?.type == .keyDown)])
    }

    func dissolve(_ done: @escaping () -> Void) {
        guard cancelDestruction == nil else { return }
        guard let view = screen?.loomView, let center = slider.releaseCenter, let panel = modal?.modal?.containerView, let backdrop = panel.superview, let host = panel.window?.contentView else {
            done()
            return
        }
        cancelDestruction = LockdownDialogsHooks.shared.startRadialDust(panel, host, view, center, backdrop, { [weak slider] in
            slider?.prepareDestructionSnapshot()
        }, { [weak self] in
            self?.cancelDestruction = nil
            done()
        })
    }

    func deliver(_ result: Value) {
        let confirmed = result == .bool(true)
        if !confirmed { slider.stopParticles() }
        guard let callback = completion else { return }
        completion = nil
        modal?.closeDirectly(animationType: confirmed ? .noneDelayed(duration: 0) : .common)
        callback(confirmed)
    }

    func closed() {
        slider.stopParticles()
        cancelDestruction?()
        cancelDestruction = nil
        let callback = completion
        completion = nil
        callback?(false)
    }

    static func makeConfiguration(title: String, information: String, action: String, completion: @escaping (Bool) -> Void) -> LoomScreenConfiguration {
        let session = LockdownConfirmationSession(completion: completion)
        let warning = warningData
        let media: LoomNativeControlFactory = { element, _ in
            guard element.style.image == "lockdownConfirm:warning" else { return nil }
            let reducedMotion = Platform.current.accessibility.reduceMotion
            return warning.flatMap { LockdownDialogsHooks.shared.makeLottieWarningView($0, NSSize(width: 104, height: 104), reducedMotion) }.map { LoomDocumentModalView.HostedControl(view: $0) }
        }
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal = { screen, interactions, size in
            let modal = LoomScreenModal(screen, modalInteractions: interactions, size: size)
            modal.onAppear = { [weak session] _ in session?.focus() }
            _ = screen.hostObject("confirmSlider") { session }
            session.modal = modal
            session.screen = screen
            return modal
        }
        return LoomScreenConfiguration(
            state: ["title": .string(title), "information": .string(information), "action": .string(action), "hasWarning": .bool(warning != nil)],
            media: media, layers: { session.slider.layer(for: $0.style.image) }, modal: modal,
            onResult: { session.deliver($0) }, onClose: { session.closed() }
        )
    }
}

final class ConfirmationSlider {
    private var displayOptionsObservation: PlatformObservation?
    var hostView: () -> LoomView? = { nil }
    private let ashField = CAMetalLayer()
    private var lastTrackTexture: MTLTexture?
    private let lockIcon = CALayer()
    private let lockAnimation = ConfirmationLockAnimation()
    private let fill = CALayer()
    private let particleField = CAMetalLayer()
    private let simulation = ConfirmationParticles()
    private let clock = ConfirmationParticleClock()
    private let particleQueue = ConfirmationParticles.particleQueue
    private var particleVisibility: CGFloat = 0
    private var particleDrawing = false
    private var particleGeneration = 0
    private var particleLink: AnyObject?
    private var particleTimer: Timer?
    private var particlesStopped = false
    private var lastParticleTime: CFTimeInterval?
    private var pendingParticleTime: CFTimeInterval = 0
    private var interacting = false
    private var displayedProgress: CGFloat = 0
    private var progressAnimator: LoomTween?
    private var tracksDrawn = false
    private var size = CGSize.zero
    private var captionScale: CGFloat = 0

    init() {
        ashField.device = ConfirmationParticleRenderer.shared?.device
        ashField.pixelFormat = .bgra8Unorm
        ashField.isOpaque = false
        ashField.framebufferOnly = true
        fill.addSublayer(particleField)
        particleField.device = ConfirmationParticleRenderer.shared?.device
        particleField.pixelFormat = .bgra8Unorm
        particleField.isOpaque = false
        particleField.framebufferOnly = false
        lockIcon.contentsGravity = .resizeAspect
        lockAnimation.updated = { [weak self] in
            guard let self else { return }
            self.renderProgress(self.displayedProgress)
        }
        let actions = Dictionary(uniqueKeysWithValues: ["position", "bounds", "frame", "contents", "contentsScale", "opacity", "hidden"].map { ($0, NSNull() as CAAction) })
        for sliderLayer in [fill, lockIcon, particleField, ashField] {
            sliderLayer.actions = actions
        }
        displayOptionsObservation = Platform.current.accessibility.observeDisplayOptions { [weak self] in self?.displayOptionsDidChange() }
    }

    func layer(for name: String) -> LoomHostedLayer? {
        switch name {
        case "lockdownConfirm:particles":
            return ConfirmationSliderLayer(fill) { [weak self] size in
                self?.size = CGSize(width: size.width, height: max(0, size.height - ConfirmationParticles.overflow * 2))
                self?.renderProgress(self?.displayedProgress ?? 0)
            }
        case "lockdownConfirm:ash":
            return ConfirmationSliderLayer(ashField) { [weak self] _ in self?.renderProgress(self?.displayedProgress ?? 0) }
        case "lockdownConfirm:lock":
            return ConfirmationSliderLayer(lockIcon) { [weak self] _ in self?.renderProgress(self?.displayedProgress ?? 0) }
        default:
            return nil
        }
    }

    private var window: NSWindow? { hostView()?.window }

    private func displayOptionsDidChange() {
        if Platform.current.accessibility.reduceMotion, let animator = progressAnimator {
            animator.invalidate()
            finishSlide?()
        }
        renderProgress(displayedProgress)
    }

    private var finishSlide: (() -> Void)?

    func stopParticles() {
        let opacity = particleField.presentation()?.opacity ?? particleField.opacity
        particlesStopped = true
        ensureParticleLink()
        if opacity > 0, !Platform.current.accessibility.reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = opacity
            fade.toValue = 0
            fade.duration = 0.16
            particleField.add(fade, forKey: "dismiss")
            ashField.add(fade, forKey: "dismiss")
        }
    }

    private func resumeParticles() {
        particlesStopped = false
        particleField.removeAnimation(forKey: "dismiss")
        ashField.removeAnimation(forKey: "dismiss")
    }

    func setInteracting(_ active: Bool) {
        interacting = active
        if active { resumeParticles() }
        ensureParticleLink()
    }

    private func setTracksDrawn(_ drawn: Bool) {
        guard tracksDrawn != drawn else { return }
        tracksDrawn = drawn
        _ = hostView()?.handle("sliderDrawing", [.bool(drawn)])
    }

    private func ensureParticleLink() {
        guard window != nil, !particlesStopped, interacting || displayedProgress != 0 || particleVisibility != 0 else {
            particleGeneration += 1
            if #available(macOS 14.0, *) { (particleLink as? CADisplayLink)?.invalidate() }
            particleLink = nil
            particleTimer?.invalidate()
            particleTimer = nil
            lastParticleTime = nil
            pendingParticleTime = 0
            particleVisibility = 0
            ashField.opacity = 0
            particleField.opacity = 0
            setTracksDrawn(false)
            return
        }
        guard particleLink == nil, particleTimer == nil else { return }
        clock.tick = { [weak self] in self?.particleTick() }
        if #available(macOS 14.0, *), let view = hostView() {
            let link = view.displayLink(target: clock, selector: #selector(ConfirmationParticleClock.fire))
            link.add(to: .main, forMode: .common)
            particleLink = link
        } else {
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.particleTick() }
            RunLoop.main.add(timer, forMode: .common)
            particleTimer = timer
        }
    }

    private func particleTick() {
        guard window != nil, !particlesStopped else { return }
        let now = CACurrentMediaTime()
        let elapsed = max(0, now - (lastParticleTime ?? now - 1 / 60))
        lastParticleTime = now
        let active = interacting || displayedProgress > 0
        let change = CGFloat(min(elapsed, 1 / 15)) / (active ? 0.16 : 1.6)
        particleVisibility = active ? min(1, particleVisibility + change) : max(0, particleVisibility - change)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ashField.opacity = 1
        particleField.opacity = 1
        CATransaction.commit()
        if !active, particleVisibility == 0 {
            ensureParticleLink()
            return
        }
        pendingParticleTime = min(pendingParticleTime + elapsed, 1 / 15)
        guard !particleDrawing else { return }
        let delta = pendingParticleTime
        pendingParticleTime = 0
        drawParticles(delta: delta)
    }

    private func drawParticles(delta: Double) {
        particleDrawing = true
        let size = self.size
        let scale = window?.backingScaleFactor ?? 2
        let progress = displayedProgress
        let reduced = Platform.current.accessibility.reduceMotion
        let background = theme.colors.grayBackground
        let emitting = interacting
        let generation = particleGeneration
        let simulation = self.simulation
        prepareCaption(scale: scale)
        particleQueue.async { [weak self] in
            let frame = simulation.advance(size: size, progress: progress, steps: 1, delta: delta, reduced: reduced, emitting: emitting)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.particleDrawing = false
                guard self.particleGeneration == generation, self.window != nil, !self.particlesStopped, self.size == size, self.window?.backingScaleFactor == scale else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                defer { CATransaction.commit() }
                guard let renderer = ConfirmationParticleRenderer.shared, let drawable = self.particleField.nextDrawable(), let command = renderer.queue.makeCommandBuffer() else { return }
                self.setTracksDrawn(true)
                renderer.encode(frame, size: size, scale: scale, background: background, texture: drawable.texture, command: command, drawsAsh: false)
                if let ashDrawable = self.ashField.nextDrawable() {
                    let canvas = self.ashField.bounds.size
                    let origin = self.fill.convert(CGPoint(x: 0, y: ConfirmationParticles.overflow + size.height), to: self.ashField)
                    renderer.encode(frame, size: size, scale: scale, background: background, texture: ashDrawable.texture, command: command, canvasSize: canvas, trackOrigin: CGPoint(x: origin.x, y: canvas.height - origin.y), drawsTrack: false)
                    command.present(ashDrawable)
                }
                command.present(drawable)
                command.commit()
                self.lastTrackTexture = drawable.texture
            }
        }
    }

    private func sliderRect(in view: LoomView) -> CGRect? {
        view.element(id: "slider").map { view.rect(of: $0) }
    }

    private func prepareCaption(scale: CGFloat) {
        guard captionScale != scale, let view = hostView(), let slider = sliderRect(in: view) else { return }
        captionScale = scale
        view.element(id: "caption")?.forEachDescendant { element in
            guard element.kind == .text,
                  let label = LoomCoreTextBackend.Label.spans(element.style.spans, font: element.style.font, color: element.effectiveForeground, theme: view.theme) else { return }
            let rect = view.rect(of: element)
            let local = CGRect(x: rect.minX - slider.minX, y: slider.maxY - rect.maxY, width: rect.width, height: rect.height)
            ConfirmationParticleRenderer.shared?.prepareCaption(label, rect: local, scale: scale)
        }
    }

    var releaseCenter: CGPoint? {
        guard let view = hostView(), let slider = sliderRect(in: view) else { return nil }
        let thumb = slider.height - 8
        return CGPoint(x: slider.minX + 4 + (slider.width - thumb - 8) * displayedProgress + thumb / 2, y: slider.midY)
    }

    func prepareDestructionSnapshot() {
        let image = lastTrackTexture.flatMap { ConfirmationParticleRenderer.shared?.snapshot($0) }
        stopParticles()
        particleField.isHidden = true
        ashField.isHidden = true
        if let image {
            setTracksDrawn(true)
            fill.contents = image
            fill.contentsGravity = .resize
            fill.contentsScale = window?.backingScaleFactor ?? 2
        }
    }

    func slide(to value: CGFloat, duration: TimeInterval, completion: @escaping () -> Void) {
        progressAnimator?.invalidate()
        progressAnimator = nil
        finishSlide = nil
        let target = min(max(value, 0), 1)
        let start = displayedProgress
        guard duration > 0 else {
            renderProgress(target)
            completion()
            return
        }
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            self.progressAnimator = nil
            self.finishSlide = nil
            self.renderProgress(target, reports: true)
            completion()
        }
        guard start != target, window != nil, !Platform.current.accessibility.reduceMotion else {
            finish()
            return
        }
        let delta: CGFloat = target - start
        let update: (CGFloat) -> Void = { [weak self] fraction in
            let response: CGFloat = Self.springResponse(fraction)
            self?.renderProgress(start + delta * response, reports: true)
        }
        finishSlide = finish
        progressAnimator = LoomTween(duration: duration, from: 0, to: 1, curve: .timing("linear"), update: update, completion: finish)
    }

    private static func springResponse(_ fraction: CGFloat) -> CGFloat {
        let time: Double = Double(fraction) * 7
        let decay: Double = exp(-time)
        let numerator: Double = 1 - (1 + time) * decay
        let denominator: Double = 1 - 8 * exp(-7.0)
        return CGFloat(numerator / denominator)
    }

    private func renderProgress(_ value: CGFloat, reports: Bool = false) {
        displayedProgress = min(max(value, 0), 1)
        let scale = Int(window?.backingScaleFactor ?? 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lockIcon.contentsScale = CGFloat(scale)
        lockIcon.contents = lockAnimation.image(progress: displayedProgress, scale: scale, reduced: Platform.current.accessibility.reduceMotion)
        ashField.contentsScale = CGFloat(scale)
        ashField.drawableSize = CGSize(width: ashField.bounds.width * ashField.contentsScale, height: ashField.bounds.height * ashField.contentsScale)
        particleField.frame = fill.bounds
        particleField.contentsScale = CGFloat(scale)
        particleField.drawableSize = CGSize(width: particleField.bounds.width * particleField.contentsScale, height: particleField.bounds.height * particleField.contentsScale)
        ensureParticleLink()
        CATransaction.commit()
        if reports { _ = hostView()?.handle("sliderShown", [.double(Double(displayedProgress))]) }
    }

    deinit {
        if #available(macOS 14.0, *) { (particleLink as? CADisplayLink)?.invalidate() }
        particleTimer?.invalidate()
        progressAnimator?.invalidate()
        displayOptionsObservation?.cancel()
    }
}

private final class ConfirmationSliderLayer: LoomHostedLayer {
    let layer: CALayer
    private let resized: (CGSize) -> Void

    init(_ layer: CALayer, resized: @escaping (CGSize) -> Void) {
        self.layer = layer
        self.resized = resized
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        resized(size)
    }
}

private final class ConfirmationLockAnimation {
    var updated: (() -> Void)?
    private var backingScale = 0
    private var images: [CGImage?] = []

    private func prepare(scale: Int) {
        guard backingScale != scale else { return }
        backingScale = scale
        let render = LockdownDialogsHooks.shared.renderLockFrames
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let images = render(scale)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.backingScale == scale else { return }
                self.images = images
                self.updated?()
            }
        }
    }

    func image(progress: CGFloat, scale: Int, reduced: Bool) -> CGImage? {
        prepare(scale: scale)
        let fraction = min(max((progress - 0.02) / 0.78, 0), 1)
        let eased = reduced ? (progress >= 0.96 ? CGFloat(1) : 0) : pow(fraction, 0.45)
        let frame = Int((eased * 10).rounded())
        return images.indices.contains(frame) ? images[frame] : nil
    }
}

private final class ConfirmationParticleClock: NSObject {
    var tick: (() -> Void)?

    @objc func fire() {
        tick?()
    }
}
