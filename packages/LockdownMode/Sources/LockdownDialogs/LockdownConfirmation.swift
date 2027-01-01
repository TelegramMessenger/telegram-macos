import Dispatch
import Foundation
import InputDataUI
import LockdownMode
import LoomApp; import LoomCore
import LoomSignalBridge
import LoomTelegramAPI
import LoomUI
import TelegramTheme
import FoundationUtils
import PlatformServices

public func presentLockdownActionConfirmation(for window: PlatformWindow, title: String, information: String, action: String, completion: @escaping (Bool) -> Void) {
    guard let environment = InputDataUIHooks.loomEnvironment(theme),
          let controller = LoomScreens.modal("alerts.lockdown_confirm", environment: environment, state: ["title": .string(title), "information": .string(LoomAsk.plainBounded(information, limit: LoomAsk.plainTextLimit)), "action": .string(action)],
                                             native: ["session": LockdownConfirmationSession(completion: completion)]) else { return }
    LoomScreens.present(controller, for: window, style: .alert)
}

public func disableLockdownMode(for window: PlatformWindow, title: String, information: String, action: String) {
    presentLockdownActionConfirmation(for: window, title: title, information: information, action: action) { if $0 { LockdownMode.isEnabled = false } }
}

final class LockdownConfirmationSession: LoomAppDataHost, LoomScreenLibrary {
    static let warningData = Bundle.module.url(forResource: "LockdownWarning", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    let slider = ConfirmationSlider()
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
        _ = view.handle("sliderRing", [.bool(Platform.current.input.currentEvent?.kind == .keyDown)])
    }

    func dissolve(_ done: @escaping () -> Void) {
        guard cancelDestruction == nil else { return }
        guard let view = screen?.loomView, let center = slider.releaseCenter, let panel = screen?.hostModal?.modal?.containerView, let backdrop = panel.superview, let host = panel.window?.contentView else {
            done()
            return
        }
        cancelDestruction = LockdownDialogsHooks.startRadialDust(panel, host, view, center, backdrop, { [weak slider] in
            slider?.prepareDestructionSnapshot()
        }, { [weak self] in
            self?.cancelDestruction = nil
            done()
        })
    }

    func finish(_ result: Value) {
        let confirmed = result == .bool(true)
        if !confirmed { slider.stopParticles() }
        guard let callback = completion else { return }
        completion = nil
        screen?.hostModal?.closeDirectly(animationType: confirmed ? .noneDelayed(duration: 0) : .common)
        callback(confirmed)
    }

    func close() {
        slider.stopParticles()
        cancelDestruction?()
        cancelDestruction = nil
        let callback = completion
        completion = nil
        callback?(false)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let warning = Self.warningData
        screen.state["hasWarning"] = .bool(warning != nil)
        screen.media = { element, _ in
            guard element.style.image == "lockdownConfirm:warning" else { return nil }
            return warning.flatMap { LoomNativeSlots.slot("lottie.once", ("LockdownWarning", $0, CGSize(width: 104, height: 104), Platform.current.accessibility.reduceMotion)) }
        }
        screen.layers = { [slider] in slider.layer(for: $0.style.image) }
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("confirmSlider") { self }
        screen.hostModal?.onAppear = { [weak self] _ in self?.focus() }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case let .confirmDissolve(event): dissolve { call.send(event, []) }
        case let .confirmSlide(target, duration, event): slider.slide(to: CGFloat(target), duration: duration) { if !event.isEmpty { call.send(event, []) } }
        case let .confirmInteracting(active): slider.setInteracting(active)
        default: break
        }
    }
}

final class ConfirmationSlider {
    private var displayOptionsObservation: PlatformObservation?
    var hostView: () -> LoomView? = { nil }
    private lazy var particleField = ConfirmationParticleField()
    private lazy var particleSurface = Hosts.current.spriteSurface(particleField.pipeline, framebufferOnly: false, hasBackdrop: true) { [weak self] size in
        self?.size = CGSize(width: size.width, height: max(0, size.height - ConfirmationParticles.overflow * 2))
        self?.renderProgress(self?.displayedProgress ?? 0)
    }
    private lazy var ashSurface = Hosts.current.spriteSurface(particleField.pipeline, framebufferOnly: true, hasBackdrop: false) { [weak self] _ in
        self?.renderProgress(self?.displayedProgress ?? 0)
    }
    private lazy var lockSurface = ImageSurface { [weak self] _ in
        self?.renderProgress(self?.displayedProgress ?? 0)
    }
    private let ticker = DisplayTicker()
    private var trackSnapshot: (() -> LoomPixelImage?)?
    private let lockAnimation = ConfirmationLockAnimation()
    private let simulation = ConfirmationParticles()
    private let particleQueue = ConfirmationParticles.particleQueue
    private var particleVisibility: CGFloat = 0
    private var particleDrawing = false
    private var particleGeneration = 0
    private var particlesStopped = false
    private var lastParticleTime: TimeInterval?
    private var pendingParticleTime: TimeInterval = 0
    private var interacting = false
    private var displayedProgress: CGFloat = 0
    private var progressAnimator: LoomTween?
    private var tracksDrawn = false
    private var size = CGSize.zero
    private var captionScale: CGFloat = 0

    init() {
        lockAnimation.updated = { [weak self] in
            guard let self else { return }
            self.renderProgress(self.displayedProgress)
        }
        displayOptionsObservation = Platform.current.accessibility.observeDisplayOptions { [weak self] in self?.displayOptionsDidChange() }
    }

    func layer(for name: String) -> LoomHostedLayer? {
        switch name {
        case "lockdownConfirm:particles":
            return particleSurface
        case "lockdownConfirm:ash":
            return ashSurface
        case "lockdownConfirm:lock":
            return lockSurface
        default:
            return nil
        }
    }

    private var hasWindow: Bool { hostView()?.window != nil }
    private var backingScale: CGFloat { hostView()?.window?.backingScaleFactor ?? 2 }

    private func displayOptionsDidChange() {
        if Platform.current.accessibility.reduceMotion, let animator = progressAnimator {
            animator.invalidate()
            finishSlide?()
        }
        renderProgress(displayedProgress)
    }

    private var finishSlide: (() -> Void)?

    func stopParticles() {
        particlesStopped = true
        ensureParticleLink()
        let reduced = Platform.current.accessibility.reduceMotion
        particleSurface.fadeOut(duration: 0.16, key: "dismiss", reduceMotion: reduced)
        ashSurface.fadeOut(duration: 0.16, key: "dismiss", reduceMotion: reduced)
    }

    private func resumeParticles() {
        particlesStopped = false
        particleSurface.cancelFade(key: "dismiss")
        ashSurface.cancelFade(key: "dismiss")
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
        guard hasWindow, !particlesStopped, particleField.pipeline != nil, interacting || displayedProgress != 0 || particleVisibility != 0 else {
            particleGeneration += 1
            ticker.stop()
            lastParticleTime = nil
            pendingParticleTime = 0
            particleVisibility = 0
            particleSurface.setOpacity(0)
            ashSurface.setOpacity(0)
            setTracksDrawn(false)
            return
        }
        guard !ticker.isRunning, let view = hostView() else { return }
        ticker.start(on: view) { [weak self] _ in
            guard let self else { return false }
            self.particleTick()
            return self.ticker.isRunning
        }
    }

    private func particleTick() {
        guard hasWindow, !particlesStopped else { return }
        let now = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
        let elapsed = max(0, now - (lastParticleTime ?? now - 1 / 60))
        lastParticleTime = now
        let active = interacting || displayedProgress > 0
        let change = CGFloat(min(elapsed, 1 / 15)) / (active ? 0.16 : 1.6)
        particleVisibility = active ? min(1, particleVisibility + change) : max(0, particleVisibility - change)
        particleSurface.setOpacity(1)
        ashSurface.setOpacity(1)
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
        let scale = backingScale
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
                guard self.particleGeneration == generation, self.hasWindow, !self.particlesStopped, self.size == size, self.backingScale == scale else { return }
                if let snapshot = self.particleField.present(frame, scale: scale, background: background, track: self.particleSurface, ash: self.ashSurface) {
                    self.setTracksDrawn(true)
                    self.trackSnapshot = snapshot
                }
            }
        }
    }

    private func sliderRect(in view: LoomView) -> CGRect? {
        view.pageRect(id: "slider")
    }

    private func prepareCaption(scale: CGFloat) {
        guard captionScale != scale, let caption else { return }
        captionScale = scale
        particleField.prepareCaption(caption.label, rect: caption.rect, scale: scale)
    }

    var caption: (label: LoomCoreTextBackend.Label, rect: CGRect)? {
        guard let view = hostView(), let slider = sliderRect(in: view), let text = view.elements(in: "caption", where: { $0.kind == .text }, limit: 1).first,
              let rect = view.pageRect(id: text.style.id),
              let label = LoomCoreTextBackend.Label.spans(text.style.spans, font: text.style.font, color: text.effectiveForeground, theme: view.theme) else { return nil }
        return (label, CGRect(x: rect.minX - slider.minX, y: slider.maxY - rect.maxY, width: rect.width, height: rect.height))
    }

    var releaseCenter: CGPoint? {
        guard let view = hostView(), let slider = sliderRect(in: view) else { return nil }
        let thumb = slider.height - 8
        return CGPoint(x: slider.minX + 4 + (slider.width - thumb - 8) * displayedProgress + thumb / 2, y: slider.midY)
    }

    func prepareDestructionSnapshot() {
        let image = trackSnapshot?()
        stopParticles()
        particleSurface.setHidden(true)
        ashSurface.setHidden(true)
        if let image {
            setTracksDrawn(true)
            particleSurface.setBackdropImage(image, scale: backingScale)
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
        guard start != target, hasWindow, !Platform.current.accessibility.reduceMotion else {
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
        let scale = Int(backingScale.rounded(.up))
        let lockImage = lockAnimation.image(progress: displayedProgress, scale: scale, reduced: Platform.current.accessibility.reduceMotion)
        let cgScale = CGFloat(scale)
        lockSurface.setImage(lockImage, scale: cgScale)
        ashSurface.updateDrawableSize(scale: cgScale)
        particleSurface.updateDrawableSize(scale: cgScale)
        ensureParticleLink()
        if reports { _ = hostView()?.handle("sliderShown", [.double(Double(displayedProgress))]) }
    }

    deinit {
        ticker.stop()
        progressAnimator?.invalidate()
        displayOptionsObservation?.cancel()
    }
}

private final class ConfirmationLockAnimation {
    var updated: (() -> Void)?
    private var backingScale = 0
    private var images: [LoomPixelImage?] = []

    private func prepare(scale: Int) {
        guard backingScale != scale else { return }
        backingScale = scale
        let render = LockdownDialogsHooks.renderLockFrames
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let images = render(scale)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.backingScale == scale else { return }
                self.images = images
                self.updated?()
            }
        }
    }

    func image(progress: CGFloat, scale: Int, reduced: Bool) -> LoomPixelImage? {
        prepare(scale: scale)
        let fraction = min(max((progress - 0.02) / 0.78, 0), 1)
        let eased = reduced ? (progress >= 0.96 ? CGFloat(1) : 0) : pow(fraction, 0.45)
        let frame = Int((eased * 10).rounded())
        return images.indices.contains(frame) ? images[frame] : nil
    }
}
