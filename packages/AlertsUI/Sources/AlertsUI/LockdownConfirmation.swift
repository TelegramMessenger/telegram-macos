import Localization
import Cocoa
import QuartzCore
import Metal
import RadialDust
import TelegramMedia
import LocalAnimations
import TelegramTheme
import TGUIKit

public func confirmLockdownAction(for window: Window, title: String, information: String, action: String, completion: @escaping (Bool) -> Void) {
    let controller = LockdownConfirmationController(title: title, information: information, action: action, completion: completion)
    showModal(with: controller, for: window, animationType: .scaleCenter)
}

private final class LockdownConfirmationController: ModalViewController {
    private let content = NSView()
    private let slider: ConfirmationSlider
    private let warningAnimation: LottiePlayerView?
    private static let warningData = Bundle.module.url(forResource: "LockdownWarning", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private var completion: ((Bool) -> Void)?
    private var destruction: RadialDustView?
    private var destroying = false

    init(title: String, information: String, action: String, completion: @escaping (Bool) -> Void) {
        self.completion = completion
        let width: CGFloat = 370
        let inset: CGFloat = 20
        let textWidth = width - 2 * inset
        let heading = NSTextField(wrappingLabelWithString: title)
        heading.font = .themed(17, weight: .bold)
        heading.textColor = theme.colors.text
        heading.alignment = .center
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let paragraph = NSAttributedString(string: information, attributes: [.font: NSFont.normal(13), .foregroundColor: theme.colors.text, .paragraphStyle: centered])
        let textHeight = ceil(paragraph.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        let bodyHeight = min(max(textHeight, 24), 150)
        let headingHeight = heading.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 100)).height ?? 22
        let animationSize: CGFloat = Self.warningData == nil ? 0 : 104
        let animationHeight = animationSize > 0 ? animationSize + 10 : 0
        let sliderHeight: CGFloat = 46
        let sliderY = inset
        let bodyY = sliderY + sliderHeight + inset
        let topInset: CGFloat = animationSize > 0 ? inset : 56
        let height = bodyY + bodyHeight + 10 + headingHeight + animationHeight + topInset
        if animationSize > 0 {
            warningAnimation = LottiePlayerView(frame: NSRect(x: (width - animationSize) / 2, y: height - inset - animationSize, width: animationSize, height: animationSize))
        } else {
            warningAnimation = nil
        }
        self.slider = ConfirmationSlider(frame: NSRect(x: inset, y: sliderY, width: textWidth, height: sliderHeight), action: action)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        bar = NavigationBarStyle(height: 0)

        heading.frame = NSRect(x: inset, y: bodyY + bodyHeight + 10, width: textWidth, height: headingHeight)
        let body = NSScrollView(frame: NSRect(x: inset, y: bodyY, width: textWidth, height: bodyHeight))
        body.drawsBackground = false
        body.hasVerticalScroller = textHeight > bodyHeight
        let text = NSTextView(frame: NSRect(origin: .zero, size: body.contentSize))
        text.isEditable = false
        text.drawsBackground = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.textContainerInset = .zero
        text.textStorage?.setAttributedString(paragraph)
        body.documentView = text

        content.wantsLayer = true
        content.layer?.masksToBounds = false
        content.frame = NSRect(x: 0, y: 0, width: width, height: height)
        if let warningAnimation {
            warningAnimation.userInteractionEnabled = false
            warningAnimation.setAccessibilityElement(false)
            content.addSubview(warningAnimation)
        }
        let closeButton = ImageButton(frame: NSRect(x: 10, y: height - 46, width: 36, height: 36))
        closeButton.set(image: NSImage(named: "Icon_Pip_Close")!.precomposed(theme.colors.text), for: .Normal)
        closeButton.setGlassEffect(size: NSMakeSize(36, 36), forceAppearance: theme.colors.listBackground.lightness < 0.5 ? .forceDark : .forceLight)
        closeButton.sizeToFit(.zero, NSMakeSize(36, 36), thatFit: true)
        closeButton.layer?.masksToBounds = false
        closeButton.autohighlight = false
        closeButton.scaleOnClick = true
        closeButton.opticalCentering = true
        closeButton.disableActions()
        closeButton.imageView.isEventLess = true
        closeButton.set(handler: { [weak self] _ in
            self?.finish(false)
        }, for: .Click)
        content.addSubview(heading)
        content.addSubview(body)
        content.addSubview(slider.ashCanvas)
        content.addSubview(slider)
        content.addSubview(closeButton)
        slider.ashCanvas.frame = content.bounds
        slider.ashCanvas.autoresizingMask = [.width, .height]
        slider.confirm = { [weak self] in self?.destroyPanel() }
    }

    override func initializer() -> NSView {
        return content
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let warningAnimation, let data = Self.warningData {
            let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let key = LottieAnimationEntryKey(key: .bundle("LockdownWarning"), size: warningAnimation.frame.size)
            warningAnimation.set(LottieAnimation(compressed: data, key: key, cachePurpose: .none, playPolicy: reducedMotion ? .framesCount(1) : .onceEnd))
        }
        readyOnce()
    }

    override func firstResponder() -> NSResponder? {
        return slider
    }

    override func returnKeyAction() -> KeyHandlerResult {
        return .invokeNext
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        slider.stopParticles()
        destruction?.cancel()
        destruction = nil
        let callback = completion
        completion = nil
        callback?(false)
    }

    override var closable: Bool { !destroying }

    override func escapeKeyAction() -> KeyHandlerResult {
        return destroying ? .invoked : super.escapeKeyAction()
    }

    private func destroyPanel() {
        guard !destroying, let panel = modal?.containerView, let backdrop = panel.superview, let host = panel.window?.contentView else { return }
        destroying = true
        let effect = RadialDustView(panel: panel, host: host, originView: slider, origin: slider.releaseCenter(in: slider), prepareFallback: { [weak self] in self?.slider.prepareDestructionSnapshot() })
        destruction = effect
        effect.start(backdrop: backdrop) { [weak self] in
            guard let self else { return }
            self.destruction = nil
            let callback = self.completion
            self.completion = nil
            self.modal?.close(animationType: .noneDelayed(duration: 0))
            callback?(true)
        }
    }

    private func finish(_ confirmed: Bool) {
        guard !destroying else { return }
        if !confirmed { slider.stopParticles() }
        let callback = completion
        completion = nil
        close()
        callback?(confirmed)
    }

    deinit {
        completion?(false)
    }
}

private final class ConfirmationAshCanvas: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ConfirmationSlider: NSView {
    let ashCanvas: NSView = ConfirmationAshCanvas()
    private let ashField = CAMetalLayer()
    private var lastTrackTexture: MTLTexture?
    var confirm: (() -> Void)?
    private static let thumbInset: CGFloat = 4
    private let thumb: NSView
    private var lockIcon: NSView?
    private let lockAnimation = ConfirmationLockAnimation()
    private let fill = NSView()
    private let caption = TextView()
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
    private var dragOrigin: CGFloat?
    private var scrollIsHorizontal: Bool?
    private var scrollRelease: DispatchWorkItem?
    private var interacting: Bool { dragOrigin != nil || scrollIsHorizontal == true }
    private var progress: CGFloat = 0
    private var displayedProgress: CGFloat = 0
    private var progressAnimator: DisplayLinkAnimator?
    private var finished = false
    private var completionStart: CFTimeInterval?
    private var completionDelivered = false
    private var completionHapticDelivered = false

    init(frame: NSRect, action: String) {
        let thumbSize = frame.height - Self.thumbInset * 2
        thumb = NSView(frame: NSRect(x: Self.thumbInset, y: Self.thumbInset, width: thumbSize, height: thumbSize))
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = thumbSize / 2
        thumb.layer?.backgroundColor = theme.colors.accent.cgColor
        super.init(frame: frame)
        wantsLayer = true
        focusRingType = .none
        layer?.cornerRadius = frame.height / 2
        layer?.masksToBounds = false

        layer?.backgroundColor = theme.colors.grayBackground.cgColor

        ashCanvas.wantsLayer = true
        ashCanvas.setAccessibilityElement(false)
        ashCanvas.setAccessibilityHidden(true)
        ashCanvas.layer?.addSublayer(ashField)
        ashField.device = ConfirmationParticleRenderer.shared?.device
        ashField.pixelFormat = .bgra8Unorm
        ashField.isOpaque = false
        ashField.framebufferOnly = true
        ashField.opacity = 0

        fill.wantsLayer = true
        fill.layer?.addSublayer(particleField)
        particleField.device = ConfirmationParticleRenderer.shared?.device
        particleField.pixelFormat = .bgra8Unorm
        particleField.isOpaque = false
        particleField.framebufferOnly = false
        particleField.opacity = 0
        fill.layer?.masksToBounds = false
        fill.setAccessibilityElement(false)
        addSubview(fill)

        let label = NSAttributedString(string: strings().lockdownConfirmationSlideToConfirm, attributes: [.font: NSFont.semibold(13), .foregroundColor: theme.colors.text])
        let layout = TextViewLayout(label, maximumNumberOfLines: 1, alignment: .center)
        layout.measure(width: frame.width - (thumbSize + Self.thumbInset) * 2)
        caption.update(layout)
        caption.setFrameOrigin(NSPoint(x: floor((frame.width - caption.frame.width) / 2), y: floor((frame.height - caption.frame.height) / 2)))
        ConfirmationParticleRenderer.shared?.prepareCaption(label, rect: caption.frame, scale: window?.backingScaleFactor ?? 2)
        caption.isSelectable = false
        caption.userInteractionEnabled = false
        caption.setAccessibilityElement(false)
        addSubview(caption)

        let icon = NSView(frame: NSRect(x: (thumbSize - 24) / 2, y: (thumbSize - 24) / 2, width: 24, height: 24))
        icon.wantsLayer = true
        icon.layer?.contentsGravity = .resizeAspect
        lockIcon = icon
        lockAnimation.updated = { [weak self] in
            guard let self else { return }
            self.renderProgress(self.displayedProgress)
        }
        icon.setAccessibilityElement(false)
        thumb.addSubview(icon)
        thumb.setAccessibilityElement(false)
        addSubview(thumb)

        let actions = Dictionary(uniqueKeysWithValues: ["position", "bounds", "frame", "contents", "contentsScale", "opacity", "backgroundColor", "cornerRadius", "borderColor", "borderWidth", "mask", "sublayers"].map { ($0, NSNull() as CAAction) })
        for sliderLayer in [layer, fill.layer, caption.layer, thumb.layer, icon.layer, particleField, ashCanvas.layer, ashField] {
            sliderLayer?.actions = actions
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(action)
        setAccessibilityHelp(strings().lockdownConfirmationSliderAccessibilityHelp)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(100)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsDidChange(_:)), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        updateProgress(0)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            cancelScroll()
            progressAnimator?.invalidate()
            progressAnimator = nil
            renderProgress(progress)
        }
        if window != nil, !isHiddenOrHasHiddenAncestor, !finished {
            resumeParticles()
        }
        prepareCaption()
        updateShimmer()
        renderProgress(displayedProgress)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        prepareCaption()
        renderProgress(displayedProgress)
    }

    @objc private func displayOptionsDidChange(_: Notification) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !finished, progressAnimator != nil {
            updateProgress(progress)
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            thumb.layer?.transform = CATransform3DIdentity
        }
        updateShimmer()
        renderProgress(displayedProgress)
        ensureParticleLink()
    }

    func stopParticles() {
        cancelScroll()
        let opacity = particleField.presentation()?.opacity ?? particleField.opacity
        particlesStopped = true
        ensureParticleLink()
        if opacity > 0, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = opacity
            fade.toValue = 0
            fade.duration = 0.16
            particleField.add(fade, forKey: "dismiss")
            ashField.add(fade, forKey: "dismiss")
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        stopParticles()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        if !finished {
            resumeParticles()
            ensureParticleLink()
        }
    }

    private func resumeParticles() {
        particlesStopped = false
        particleField.removeAnimation(forKey: "dismiss")
        ashField.removeAnimation(forKey: "dismiss")
    }

    override func layout() {
        super.layout()
        renderProgress(displayedProgress)
    }

    private func ensureParticleLink() {
        guard window != nil, !particlesStopped, !isHiddenOrHasHiddenAncestor, interacting || displayedProgress != 0 || particleVisibility != 0 else {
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
            layer?.backgroundColor = theme.colors.grayBackground.cgColor
            caption.alphaValue = 1
            return
        }
        guard particleLink == nil, particleTimer == nil else { return }
        clock.tick = { [weak self] in self?.particleTick() }
        if #available(macOS 14.0, *) {
            let link = displayLink(target: clock, selector: #selector(ConfirmationParticleClock.fire))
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
        updateCompletion(at: now)
        guard !particlesStopped else { return }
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
        let size = bounds.size
        let scale = window?.backingScaleFactor ?? 2
        let progress = displayedProgress
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let background = theme.colors.grayBackground
        let emitting = interacting && !finished
        let generation = particleGeneration
        let simulation = self.simulation
        particleQueue.async { [weak self] in
            let frame = simulation.advance(size: size, progress: progress, steps: 1, delta: delta, reduced: reduced, emitting: emitting)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.particleDrawing = false
                guard self.particleGeneration == generation, self.window != nil, !self.particlesStopped, self.bounds.size == size, self.window?.backingScaleFactor == scale else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                defer { CATransaction.commit() }
                guard let renderer = ConfirmationParticleRenderer.shared else {
                    return
                }
                guard let drawable = self.particleField.nextDrawable() else {
                    return
                }
                if let command = renderer.queue.makeCommandBuffer() {
                    self.layer?.backgroundColor = NSColor.clear.cgColor
                    self.caption.alphaValue = 0
                    renderer.encode(frame, size: size, scale: scale, background: background, texture: drawable.texture, command: command, drawsAsh: false)
                    if let ashDrawable = self.ashField.nextDrawable() {
                        renderer.encode(frame, size: size, scale: scale, background: background, texture: ashDrawable.texture, command: command, canvasSize: self.ashCanvas.bounds.size, trackOrigin: self.convert(.zero, to: self.ashCanvas), drawsTrack: false)
                        command.present(ashDrawable)
                    }
                    command.present(drawable)
                    command.commit()
                    self.lastTrackTexture = drawable.texture
                }
            }
        }
    }

    private func prepareCaption() {
        if let label = caption.textLayout?.attributedString {
            ConfirmationParticleRenderer.shared?.prepareCaption(label, rect: caption.frame, scale: window?.backingScaleFactor ?? 2)
        }
    }

    private func updateShimmer() {
        caption.setIsTextShimmering(window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        layer?.borderColor = theme.colors.text.withAlphaComponent(0.65).cgColor
        layer?.borderWidth = NSApp.currentEvent?.type == .keyDown ? 2 : 0
        return true
    }

    override func resignFirstResponder() -> Bool {
        layer?.borderWidth = 0
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        guard !finished else { return }
        if scrollIsHorizontal == true { return }
        cancelScroll()
        let x = convert(event.locationInWindow, from: nil).x
        guard abs(x - thumb.frame.midX) <= thumb.frame.width / 2 + 5 else { return }
        window?.makeFirstResponder(self)
        layer?.borderWidth = 0
        resumeParticles()
        dragOrigin = x - displayedProgress * travel
        updateProgress(displayedProgress)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragOrigin else { return }
        updateProgress((convert(event.locationInWindow, from: nil).x - dragOrigin) / travel)
        if progress >= 1 { commit() }
    }

    override func mouseUp(with event: NSEvent) {
        guard dragOrigin != nil else { return }
        mouseDragged(with: event)
        dragOrigin = nil
        if progress >= 0.96 {
            commit()
        } else {
            updateProgress(0, duration: 0.36)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else { return }
        guard !finished, dragOrigin == nil, !particlesStopped, travel > 0 else { return }
        let momentum = !event.momentumPhase.isEmpty
        if !momentum, event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            if scrollIsHorizontal == true {
                finishScroll(cancelled: true)
            }
            cancelScroll()
        }
        if momentum {
            guard scrollIsHorizontal == true else {
                super.scrollWheel(with: event)
                return
            }
        } else if scrollIsHorizontal == nil {
            guard !event.phase.isEmpty else { return }
            if event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
                scrollIsHorizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                if scrollIsHorizontal == true {
                    window?.makeFirstResponder(self)
                    layer?.borderWidth = 0
                    resumeParticles()
                    updateProgress(displayedProgress)
                }
            }
        }
        guard scrollIsHorizontal == true else {
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                scrollIsHorizontal = nil
            }
            super.scrollWheel(with: event)
            return
        }
        scrollRelease?.cancel()
        scrollRelease = nil
        let delta = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        updateProgress(progress + delta / travel)
        if event.phase.contains(.cancelled) || event.momentumPhase.contains(.cancelled) {
            finishScroll(cancelled: true)
        } else if progress >= 0.96 {
            commit()
        } else if event.momentumPhase.contains(.ended) {
            finishScroll(cancelled: false)
        } else if event.phase.contains(.ended), !momentum {
            let release = DispatchWorkItem { [weak self] in
                self?.finishScroll(cancelled: false)
            }
            scrollRelease = release
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: release)
        }
    }

    private func cancelScroll() {
        scrollRelease?.cancel()
        scrollRelease = nil
        scrollIsHorizontal = nil
    }

    private func finishScroll(cancelled: Bool) {
        cancelScroll()
        guard !finished else { return }
        if !cancelled, progress >= 0.96 {
            commit()
        } else {
            updateProgress(0, duration: 0.36)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123:
            if !event.isARepeat { _ = accessibilityPerformDecrement() }
        case 124:
            if !event.isARepeat { _ = accessibilityPerformIncrement() }
        case 36, 76:
            _ = accessibilityPerformPress()
        case 48:
            if let nextKeyView { window?.makeFirstResponder(nextKeyView) }
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformIncrement() -> Bool {
        guard !finished else { return false }
        updateProgress(progress + 0.25, duration: 0.26)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard !finished else { return false }
        updateProgress(progress - 0.25, duration: 0.26)
        return true
    }

    override func accessibilityPerformPress() -> Bool {
        guard progress == 1, !finished else { return false }
        commit()
        return true
    }

    private var travel: CGFloat { bounds.width - thumb.frame.width - Self.thumbInset * 2 }

    private func commit() {
        guard !finished else { return }
        finished = true
        cancelScroll()
        dragOrigin = nil
        updateProgress(1, duration: 0.07) { [weak self] in
            self?.playCompletion()
        }
    }

    private func playCompletion() {
        guard window != nil, !particlesStopped else { return }
        completionStart = CACurrentMediaTime()
        updateCompletion(at: CACurrentMediaTime())
        ensureParticleLink()
    }

    private func updateCompletion(at now: CFTimeInterval) {
        guard let start = completionStart else { return }
        let elapsed = now - start
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if elapsed >= (reduced ? 0 : ConfirmationWave.duration), !completionHapticDelivered {
            completionHapticDelivered = true
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
        let scale = reduced ? 1 : ConfirmationWave.scale(at: elapsed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumb.layer?.transform = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(thumb.bounds.midX, thumb.bounds.midY, 0), scale, scale, 1), -thumb.bounds.midX, -thumb.bounds.midY, 0)
        CATransaction.commit()
        if !completionDelivered, elapsed >= (reduced ? 0 : ConfirmationWave.duration) {
            completionDelivered = true
            completionStart = nil
            thumb.layer?.transform = CATransform3DIdentity
            confirm?()
        }
    }

    func releaseCenter(in view: NSView) -> CGPoint {
        return thumb.convert(CGPoint(x: thumb.bounds.midX, y: thumb.bounds.midY), to: view)
    }

    func prepareDestructionSnapshot() {
        let image = lastTrackTexture.flatMap { ConfirmationParticleRenderer.shared?.snapshot($0) }
        stopParticles()
        particleField.isHidden = true
        ashField.isHidden = true
        if let image {
            caption.alphaValue = 0
            fill.layer?.contents = image
            fill.layer?.contentsGravity = .resize
            fill.layer?.contentsScale = window?.backingScaleFactor ?? 2
        }
    }

    private func updateProgress(_ value: CGFloat, duration: TimeInterval? = nil, completion: (() -> Void)? = nil) {
        progressAnimator?.invalidate()
        progressAnimator = nil
        let target = min(max(value, 0), 1)
        progress = target
        setAccessibilityValue(Int((target * 100).rounded()))

        let start = displayedProgress
        if let duration, start != target, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let delta: CGFloat = target - start
            let update: (CGFloat) -> Void = { [weak self] fraction in
                let response: CGFloat = Self.springResponse(fraction)
                self?.renderProgress(start + delta * response)
            }
            let finish: () -> Void = { [weak self] in
                guard let self else { return }
                self.progressAnimator = nil
                self.renderProgress(target)
                completion?()
            }
            progressAnimator = DisplayLinkAnimator(duration: duration, from: 0, to: 1, timingFunction: CAMediaTimingFunction(name: .linear), update: update, completion: finish)
        } else {
            renderProgress(target)
            completion?()
        }
    }

    private static func springResponse(_ fraction: CGFloat) -> CGFloat {
        let time: Double = Double(fraction) * 7
        let decay: Double = exp(-time)
        let numerator: Double = 1 - (1 + time) * decay
        let denominator: Double = 1 - 8 * exp(-7.0)
        return CGFloat(numerator / denominator)
    }

    private func renderProgress(_ value: CGFloat) {
        displayedProgress = min(max(value, 0), 1)
        let scale = Int(window?.backingScaleFactor ?? 2)
        lockIcon?.layer?.contentsScale = CGFloat(scale)
        lockIcon?.layer?.contents = lockAnimation.image(progress: displayedProgress, scale: scale, reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let distance = travel * displayedProgress
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumb.setFrameOrigin(NSPoint(x: Self.thumbInset + distance, y: Self.thumbInset))
        thumb.layer?.backgroundColor = confirmationThumbColor(progress: displayedProgress).cgColor
        fill.frame = bounds.insetBy(dx: 0, dy: -ConfirmationParticles.overflow)
        ashField.frame = ashCanvas.bounds
        ashField.contentsScale = window?.backingScaleFactor ?? 2
        ashField.drawableSize = CGSize(width: ashField.bounds.width * ashField.contentsScale, height: ashField.bounds.height * ashField.contentsScale)
        particleField.frame = fill.bounds
        particleField.contentsScale = window?.backingScaleFactor ?? 2
        particleField.drawableSize = CGSize(width: particleField.bounds.width * particleField.contentsScale, height: particleField.bounds.height * particleField.contentsScale)
        ensureParticleLink()
        CATransaction.commit()
    }

    deinit {
        scrollRelease?.cancel()
        if #available(macOS 14.0, *) { (particleLink as? CADisplayLink)?.invalidate() }
        particleTimer?.invalidate()
        progressAnimator?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}

private final class ConfirmationLockAnimation {
    var updated: (() -> Void)?
    private var backingScale = 0
    private var images: [CGImage?] = []

    private static func render(scale: Int, data: Data) -> [CGImage?] {
        let colors = [LottieColor(keyPath: "**", color: .white)]
        let key = LottieAnimationEntryKey(key: .bundle(LocalAnimatedSticker.menu_lock.rawValue), size: CGSize(width: 24, height: 24), backingScale: scale, colors: colors)
        guard let renderer = LottieAnimation(compressed: data, key: key, cachePurpose: .none, colors: colors).initialize() else { return [] }
        return (0...10).map { renderer.renderWaiting(at: Int32($0), timeout: 1)?.image }
    }

    func prepare(scale: Int, synchronous: Bool = false) {
        guard backingScale != scale else { return }
        guard let data = LocalAnimatedSticker.menu_lock.data else { return }
        backingScale = scale
        if synchronous {
            images = DispatchQueue.global(qos: .userInitiated).sync { Self.render(scale: scale, data: data) }
        } else {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let images = Self.render(scale: scale, data: data)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.backingScale == scale else { return }
                    self.images = images
                    self.updated?()
                }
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

@_spi(LockdownConfirmationLab) public func renderLockdownConfirmationLabSnapshots(receive: (String, CGImage) throws -> Void) throws {
    let size = CGSize(width: 330, height: 46)
    let lockAnimation = ConfirmationLockAnimation()
    lockAnimation.prepare(scale: 2, synchronous: true)
    let label = NSAttributedString(string: strings().lockdownConfirmationSlideToConfirm, attributes: [.font: NSFont.semibold(13), .foregroundColor: theme.colors.text])
    let labelSize = label.size()
    ConfirmationParticleRenderer.shared?.prepareCaption(label, rect: CGRect(x: floor((size.width - labelSize.width) / 2), y: floor((size.height - labelSize.height) / 2), width: ceil(labelSize.width), height: ceil(labelSize.height)), scale: 2)
    for progress in [CGFloat(0), 0.3, 0.6, 0.9, 1] {
        let simulation = ConfirmationParticles()
        for frame in 0...1 {
            let background = theme.colors.grayBackground
            guard let particles = ConfirmationParticles.particleQueue.sync(execute: {
                if frame == 0 {
                    for step in 0..<60 {
                        _ = simulation.advance(size: size, progress: progress * CGFloat(step) / 60, steps: 1)
                    }
                }
                return simulation.renderForLab(size: size, progress: progress, scale: 2, steps: 2, background: background)
            }) else {
                throw NSError(domain: "LockdownParticleSnapshots", code: 1, userInfo: [NSLocalizedDescriptionKey: "Metal offscreen rendering unavailable"])
            }
            let context = CGContext(data: nil, width: 660, height: 188, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.scaleBy(x: 2, y: 2)
            context.translateBy(x: 0, y: ConfirmationParticles.overflow)
            context.draw(particles, in: CGRect(x: 0, y: -ConfirmationParticles.overflow, width: size.width, height: size.height + ConfirmationParticles.overflow * 2))
            let x = 4 + (size.width - 46) * progress
            context.setFillColor(confirmationThumbColor(progress: progress).cgColor)
            context.fillEllipse(in: CGRect(x: x, y: 4, width: 38, height: 38))
            if let lock = lockAnimation.image(progress: progress, scale: 2, reduced: false) {
                context.saveGState()
                context.translateBy(x: x + 7, y: 35)
                context.scaleBy(x: 1, y: -1)
                context.draw(lock, in: CGRect(x: 0, y: 0, width: 24, height: 24))
                context.restoreGState()
            }
            let name = "\(theme.colors.grayBackground.lightness < 0.5 ? "dark" : "light")-\(Int(progress * 100))-\(frame).png"
            try receive(name, context.makeImage()!)
        }
    }
}
