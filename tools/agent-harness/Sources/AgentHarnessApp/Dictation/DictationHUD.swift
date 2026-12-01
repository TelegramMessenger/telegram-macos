import AppKit
import os
import HarnessCore
import QuartzCore

final class DictationHUDPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(origin: .zero, size: HUDContent.window), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        level = .statusBar
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class DictationHUD: NSObject {
    static let shared = DictationHUD()
    static let followInterval = 0.016

    static var tuningFile: URL {
        HarnessPaths().root.appendingPathComponent("dot-scope.json")
    }

    var bottom = false
    var meterSource: DictationMeter?
    private var model: DictationIndicatorModel
    private var panel: DictationHUDPanel?
    private var scope: DotScopeMetalView?
    private var placed: HUDPlaced?
    private var layout = HUDLayout()
    private var shown = false
    private var dark = false
    private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var followed = 0.0
    private var announced: String?
    private var livePanel: DictationLiveTextPanel?
    private var liveView: DictationLiveTextView?
    private var liveSession: UInt64?
    private var liveGeneration = 0
    private var noticeWork: DispatchWorkItem?
    static let noticeDuration: TimeInterval = 2.8
    private var liveOrigin: NSPoint?
    private var lastDraw: DotScopeDraw?

    private override init() {
        model = DictationIndicatorModel(tuning: DotScopeTuning.load(from: Self.tuningFile), now: CACurrentMediaTime())
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged(_:)), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    var tuning: DotScopeTuning {
        model.tuning
    }

    var visible: Bool {
        shown
    }

    func prepare() {
        guard panel == nil else { return }
        let panel = DictationHUDPanel()
        let scope = DotScopeMetalView(frame: NSRect(origin: .zero, size: HUDContent.window))
        scope.autoresizingMask = [.width, .height]
        scope.step = { [unowned self] now, dt in
            self.frame(now: now, dt: dt)
        }
        scope.idle = { [unowned self] in
            self.hide()
        }
        panel.contentView = scope
        self.panel = panel
        self.scope = scope
        DispatchQueue.global(qos: .userInitiated).async {
            let compiled = DotScopeRendererBox.compile()
            Task { @MainActor in
                self.scope?.install(compiled.renderer)
            }
        }
    }

    func handle(_ event: DictationIndicatorEvent) {
        prepare()
        switch event {
        case .started:
            placed = nil
            dark = Self.systemDark()
            if noticeWork != nil {
                noticeWork?.cancel()
                noticeWork = nil
                hideLive(animated: false)
            }
        case .configure:
            placed = nil
        default:
            break
        }
        model.handle(event, now: CACurrentMediaTime(), reduceMotion: reduceMotion)
        switch event {
        case .discarded, .cancelled, .failed, .reset:
            hideLive(animated: false)
        case .jobCompleted(let job), .jobFailed(let job), .jobCancelled(let job):
            if job == liveSession {
                hideLive(animated: true)
            }
        default:
            break
        }
        announce(after: event)
        if Self.shows(event) || (shown && !Self.isMeter(event)) {
            show()
        }
    }

    func transcript(_ update: DictationTranscriptUpdate, session: UInt64) {
        guard shown, model.active else { return }
        if let liveSession, session < liveSession {
            return
        }
        prepareLive()
        guard let livePanel, let liveView else { return }
        if session != liveSession {
            liveSession = session
            liveView.reset()
        }
        liveView.dark = dark
        liveView.reduceMotion = reduceMotion
        liveView.show(committed: update.committed, volatile: update.volatile)
        placeLive()
        if !livePanel.isVisible, !liveView.isEmpty {
            livePanel.orderFrontRegardless()
        }
    }

    private func prepareLive() {
        guard livePanel == nil else { return }
        let panel = DictationLiveTextPanel()
        let view = DictationLiveTextView(frame: NSRect(origin: .zero, size: DictationLiveTextView.panelSize))
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        livePanel = panel
        liveView = view
    }

    private func placeLive() {
        guard let livePanel, livePanel.isVisible || !(liveView?.isEmpty ?? true), let placed else { return }
        let content = HUDPlacement.content(islandSpread: Double(model.tuning.islandSpread))
        let span = HUDPlacement.plateSpan(placed, content: content)
        let size = DictationLiveTextView.panelSize
        let middle = Double(placed.topLeft.x) + Double(HUDContent.window.width) / 2 + Double(placed.layout.center.x)
        let gap = 2.0
        let y = bottom ? span.top + gap : span.bottom - gap - Double(size.height)
        let origin = NSPoint(x: middle - Double(size.width) / 2, y: y)
        livePanel.level = NSWindow.Level(rawValue: placed.windowLevel)
        let centre = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        Self.flightOrigin.withLock { $0 = centre }
        if origin != liveOrigin {
            liveOrigin = origin
            livePanel.setFrameOrigin(origin)
        }
    }

    private func hideLive(animated: Bool) {
        liveGeneration += 1
        let generation = liveGeneration
        guard let livePanel, livePanel.isVisible else {
            liveView?.reset()
            return
        }
        guard animated, !reduceMotion else {
            livePanel.orderOut(nil)
            liveView?.reset()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            livePanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.liveGeneration == generation else { return }
                livePanel.orderOut(nil)
                livePanel.alphaValue = 1
                self.liveView?.reset()
            }
        })
    }

    nonisolated static let flightOrigin = OSAllocatedUnfairLock<CGPoint?>(initialState: nil)
    private var lastDuckFlight: CFTimeInterval = -100
    private var lastFlightFromDuck = false

    func fly(_ words: [String], to caret: DictationCaret, duration: Double, intensity: CGFloat) {
        let count = min(words.count, DictationFlight.maximumWords)
        guard count > 0, !reduceMotion else { return }
        var rects: [CGRect] = []
        let pill = liveView.flatMap { liveView in livePanel?.isVisible == true && !liveView.isEmpty ? liveView : nil }
        let duck = DictationDuckBoard.shared.source(toward: caret.rect)
        if let mouth = duck?.mouth {
            _ = pill?.takeFlights(count)
            rects = Array(repeating: CGRect(x: mouth.x - 3, y: mouth.y - 3, width: 6, height: 6), count: count)
            DictationDuckBoard.shared.cue(.words, count: count, every: DictationFlight.stagger, at: ProcessInfo.processInfo.systemUptime)
            lastDuckFlight = CACurrentMediaTime()
            lastFlightFromDuck = true
        } else if let pill {
            lastFlightFromDuck = false
            rects = pill.takeFlights(count)
        } else if let panel, panel.isVisible {
            lastFlightFromDuck = false
            rects = Array(repeating: CGRect(x: panel.frame.midX - 8, y: panel.frame.midY - 8, width: 16, height: 16), count: count)
        }
        guard rects.count == count else { return }
        DictationFlightOverlay.shared.slowMotion = DictationFlightOverlay.shared.testSpeed
        DictationFlightOverlay.shared.fly(zip(words, rects).map { DictationFlightOverlay.Word(text: $0, from: $1) }, to: caret, duration: duration, intensity: intensity, dark: dark, tint: duck?.tint, spray: duck != nil)
    }

    func meter(samples: [Float]) {
        if let event = DictationIndicatorEvent.meter(samples: samples) {
            handle(event)
        }
    }

    func completed(job: UInt64, copied: Bool, message: String? = nil) {
        handle(.jobCompleted(job: job))
        if !copied, lastFlightFromDuck, CACurrentMediaTime() - lastDuckFlight < 5 {
            DictationDuckBoard.shared.cue(.smile, at: ProcessInfo.processInfo.systemUptime + 0.3)
        }
        announce(message ?? (copied ? L10n.tr("dictationHUD.copied") : L10n.tr("dictationHUD.pasted")))
        if let message {
            notice(message)
        }
    }

    private func notice(_ text: String) {
        prepareLive()
        guard let livePanel, let liveView else { return }
        if placed == nil {
            place()
        }
        liveGeneration += 1
        liveSession = nil
        liveView.reset()
        liveView.dark = dark
        liveView.reduceMotion = reduceMotion
        liveView.show(committed: text, volatile: "")
        placeLive()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : 0.12
            livePanel.animator().alphaValue = 1
        }
        livePanel.orderFrontRegardless()
        noticeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.noticeWork = nil
                self.hideLive(animated: true)
            }
        }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.noticeDuration, execute: work)
    }

    func announce(_ text: String) {
        announced = text
        NSAccessibility.post(
            element: NSApplication.shared,
            notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    private func announce(after event: DictationIndicatorEvent) {
        let text: String
        switch event {
        case .started:
            announced = nil
            text = L10n.tr("dictationHUD.dictating")
        case .submitted, .transcribing, .processing:
            text = L10n.tr("dictationHUD.transcribing")
        case .failed, .jobFailed:
            text = L10n.tr("dictationHUD.dictation.failed")
        case .reset, .discarded, .cancelled:
            announced = nil
            return
        default:
            return
        }
        if announced != text {
            announce(text)
        }
    }

    private func show() {
        guard let panel, let scope else { return }
        if !shown {
            dark = Self.systemDark()
        }
        place()
        if !shown {
            shown = true
            panel.orderFrontRegardless()
        }
        scope.start()
    }

    private func hide() {
        shown = false
        placed = nil
        panel?.orderOut(nil)
        if noticeWork == nil {
            hideLive(animated: false)
        }
    }

    private func place() {
        guard let panel, let screen = Self.pointerScreen() else { return }
        let tuning = model.tuning
        var metrics = Self.metrics(screen)
        if tuning.pretendNotch {
            metrics = metrics.pretendingNotch
        }
        let next = HUDPlacement.place(tuning.placement, screen: metrics, content: HUDPlacement.content(islandSpread: Double(tuning.islandSpread)), bottom: bottom)
        guard next != placed else { return }
        placed = next
        layout = next.layout
        model.setIsland(next.layout.island)
        panel.level = NSWindow.Level(rawValue: next.windowLevel)
        panel.setFrameTopLeftPoint(next.topLeft)
    }

    private func frame(now: Double, dt: Double) -> DotScopeDraw? {
        if now - followed >= Self.followInterval {
            followed = now
            place()
            placeLive()
        }
        guard model.active else { return nil }
        if let meterSource {
            let reading = meterSource.reading(now: DictationClock.now())
            model.handle(.meter(average: reading?.rms ?? 0, peak: reading?.peak ?? 0), now: now, reduceMotion: reduceMotion)
        }
        let frame = model.step(now: now, dt: dt, reduceMotion: reduceMotion)
        guard model.active else { return nil }
        let draw = DotScopeDraw(frame: frame, layout: layout, dark: dark)
        lastDraw = draw
        return draw
    }

    var frameStats: (drawn: Int, skipped: Int, inFlight: Int) {
        scope?.frameStats ?? (0, 0, 0)
    }

    func snapshot(to url: URL) -> [String: Any]? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var scopeImage: CGImage?
        if let draw = lastDraw, panel?.isVisible == true, let scope, let renderer = scope.renderer {
            let scale = scope.window?.backingScaleFactor ?? 2
            let width = Int((scope.bounds.width * scale).rounded())
            let height = Int((scope.bounds.height * scale).rounded())
            guard width > 0, height > 0, let texture = renderer.makeTexture(width: width, height: height) else { return nil }
            let uniforms = DotScopeUniforms(frame: draw.frame, layout: draw.layout, resolution: SIMD2<Float>(Float(width), Float(height)), backingScale: Float(scale), dark: draw.dark)
            guard var bytes = try? renderer.renderBGRA(uniforms, dots: draw.frame.dots, into: texture) else { return nil }
            let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            scopeImage = bytes.withUnsafeMutableBytes { raw -> CGImage? in
                CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: info.rawValue)?.makeImage()
            }
            guard scopeImage != nil else { return nil }
        }
        var liveImage: CGImage?
        if let liveView, let livePanel, livePanel.isVisible, let rep = liveView.bitmapImageRepForCachingDisplay(in: liveView.bounds) {
            liveView.cacheDisplay(in: liveView.bounds, to: rep)
            liveImage = rep.cgImage
        }
        guard scopeImage != nil || liveImage != nil else {
            return DictationFlightOverlay.shared.snapshot(to: url) ? ["path": url.path, "flight": url.path] : nil
        }
        let width = scopeImage?.width ?? 0
        let height = scopeImage?.height ?? 0
        let liveHeight = liveImage?.height ?? 0
        let canvasWidth = max(width, liveImage?.width ?? 0)
        let canvasHeight = height + liveHeight
        guard let context = CGContext(data: nil, width: canvasWidth, height: canvasHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
        if let scopeImage {
            context.draw(scopeImage, in: CGRect(x: (canvasWidth - width) / 2, y: liveHeight, width: width, height: height))
        }
        if let liveImage {
            context.draw(liveImage, in: CGRect(x: (canvasWidth - liveImage.width) / 2, y: 0, width: liveImage.width, height: liveImage.height))
        }
        guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        do {
            try data.write(to: url)
        } catch {
            return nil
        }
        var result: [String: Any] = ["path": url.path, "width": canvasWidth, "height": canvasHeight, "live": liveImage != nil, "scope": scopeImage != nil]
        let flight = url.deletingPathExtension().appendingPathExtension("flight.png")
        if DictationFlightOverlay.shared.snapshot(to: flight) {
            result["flight"] = flight.path
        }
        return result
    }

    @objc private func displayOptionsChanged(_ notification: Notification) {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func shows(_ event: DictationIndicatorEvent) -> Bool {
        switch event {
        case .started, .submitted, .transcribing, .processing, .failed:
            return true
        default:
            return false
        }
    }

    static func isMeter(_ event: DictationIndicatorEvent) -> Bool {
        if case .meter = event {
            return true
        }
        return false
    }

    static func systemDark() -> Bool {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func pointerScreen() -> NSScreen? {
        let screens = NSScreen.screens
        let main = NSScreen.main.flatMap { screens.firstIndex(of: $0) }
        guard let index = HUDPlacement.screenIndex(containing: NSEvent.mouseLocation, in: screens.map(\.frame), main: main) else {
            return NSScreen.main
        }
        return screens[index]
    }

    static func metrics(_ screen: NSScreen) -> HUDScreen {
        HUDScreen(
            frame: screen.frame,
            visible: screen.visibleFrame,
            safeAreaTop: Double(screen.safeAreaInsets.top),
            auxiliaryTopLeft: screen.auxiliaryTopLeftArea,
            auxiliaryTopRight: screen.auxiliaryTopRightArea,
            statusBarThickness: Double(NSStatusBar.system.thickness),
            backingScale: Double(screen.backingScaleFactor)
        )
    }
}
