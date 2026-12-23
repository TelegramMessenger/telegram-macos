import LoomAppKit
import SceneSimulation
import Foundation
import PlatformServices

enum ThemeDissolveRenderer {
    static let shared = LoomSnapshotPipeline(bundle: sceneEffectsResourceBundle(), vertex: "themeDissolveVertex", fragment: "themeDissolveFragment")
}

final class ThemeDissolveRun {
    private static var active: [ObjectIdentifier: ThemeDissolveRun] = [:]

    let view: LoomSnapshotSurface
    private let snapshot: LoomTextureSource
    private var draw: LoomSnapshotDraw?
    private let plan: ThemeDissolvePlan
    var mirrored: Bool { plan.mirrored }
    private let windowID: ObjectIdentifier
    private let lock = NSLock()
    private var link: PlatformDisplayClock?
    private var pacing = DissolvePacing()
    private var finished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pacing.finished
    }
    private var displayOptions: PlatformObservation?
    private var observers: [NSObjectProtocol] = []

    init(window: MacSnapshotWindow, contentView: MacSnapshotHost, image: LoomTextureSource, style: ThemeDissolveStyle, intoDark: Bool, bubbled: Bool?) {
        let scale = window.backingScaleFactor, size = contentView.frame.size
        self.windowID = ObjectIdentifier(window)
        self.snapshot = image
        self.plan = ThemeDissolvePlan(style: style, size: size, intoDark: intoDark, bubbled: bubbled)
        self.view = LoomSnapshotSurface(frame: contentView.bounds, image: image, scale: scale, drawableSize: CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded()))
    }

    static func cancel(in window: MacSnapshotWindow) -> Bool {
        guard let run = active[ObjectIdentifier(window)] else { return false }
        run.finish()
        return true
    }

    fileprivate static func begin(in window: MacSnapshotWindow, snapshot: LoomTextureSource, style: ThemeDissolveStyle, intoDark: Bool, bubbled: Bool?) -> Bool {
        assert(Thread.isMainThread)
        guard let aligned = alignedSnapshot(snapshot, for: window), let run = make(in: window, snapshot: aligned, style: style, intoDark: intoDark, bubbled: bubbled) else { return false }
        return run.start(in: window)
    }

    fileprivate static func make(in window: MacSnapshotWindow, snapshot: LoomTextureSource, style: ThemeDissolveStyle, intoDark: Bool, bubbled: Bool?) -> ThemeDissolveRun? {
        guard ThemeDissolve.isAvailable, style.duration.isFinite, style.duration > 0, let contentView = window.contentHost as? MacSnapshotHost, !contentView.bounds.isEmpty else { return nil }
        return ThemeDissolveRun(window: window, contentView: contentView, image: snapshot, style: style, intoDark: intoDark, bubbled: bubbled)
    }

    static func alignedSnapshot(_ snapshot: LoomTextureSource, for window: MacSnapshotWindow) -> LoomTextureSource? {
        guard let contentView = window.contentHost as? MacSnapshotHost, !contentView.bounds.isEmpty, !contentView.frame.isEmpty else { return nil }
        guard let crop = SnapshotCrop.resolve(pixels: CGSize(width: snapshot.width, height: snapshot.height),
            content: contentView.frame.size, windowHeight: window.frame.height, scale: window.backingScaleFactor) else { return nil }
        switch crop {
        case .unchanged: return snapshot
        case let .region(rect): return snapshot.cropped(to: rect)
        }
    }

    fileprivate func start(in window: MacSnapshotWindow) -> Bool {
        assert(Thread.isMainThread)
        guard !Platform.current.accessibility.reduceMotion, let contentView = window.contentHost as? MacSnapshotHost,
              Self.alignedSnapshot(snapshot, for: window) != nil else { return false }
        _ = Self.cancel(in: window)
        guard startLink(display: Platform.current.screens.screen(for: window.frame)?.displayID) else { return false }
        attach(to: contentView, in: window)
        return true
    }

    fileprivate func cover(_ window: MacSnapshotWindow) -> Bool {
        guard let contentView = window.contentHost as? MacSnapshotHost else {
            return false
        }
        view.attach(to: contentView, resize: true)
        return true
    }

    fileprivate func fadeCover() {
        view.fade(0.25) { [view] in view.surface.removeFromSuperlayer() }
    }

    func attach(to contentView: MacSnapshotHost, in window: MacSnapshotWindow) {
        view.attach(to: contentView)
        Self.active[windowID] = self
        displayOptions = Platform.current.accessibility.observeDisplayOptions { [weak self] in
            DispatchQueue.main.async { self?.displayOptionsChanged(reduceMotion: Platform.current.accessibility.reduceMotion) }
        }
        let center = NotificationCenter.default
        for name in [Platform.current.application.notification(.windowDidResize), Platform.current.application.notification(.windowWillClose), Platform.current.application.notification(.windowDidChangeBacking)] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.finish()
            })
        }
        DispatchQueue.main.async { [weak self] in
            self?.signal(.mainFree)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + plan.duration) { [weak self] in
            self?.finish()
        }
    }

    func displayOptionsChanged(reduceMotion: Bool) {
        if reduceMotion { finish() }
    }

    private func startLink(display: UInt32?) -> Bool {
        guard let clock = Platform.current.displayClock(display: display, frame: { [weak self] in self?.tick(now: $0) }) else { return false }
        lock.lock()
        link = clock
        lock.unlock()
        guard clock.start() else {
            stopLink()
            return false
        }
        return true
    }

    private func signal(_ event: DissolvePacing.Event) {
        lock.lock()
        let ready = pacing.signal(event, now: ProcessInfo.processInfo.systemUptime)
        lock.unlock()
        if ready {
            if Thread.isMainThread { hideSnapshot() }
            else { DispatchQueue.main.async { [weak self] in self?.hideSnapshot() } }
        }
    }

    private func hideSnapshot() {
        guard !finished else { return }
        view.hideSnapshot()
    }

    private func tick(now: Double) {
        lock.lock()
        if link == nil || !pacing.canSubmit {
            lock.unlock()
            return
        }
        if draw == nil {
            lock.unlock()
            guard let prepared = ThemeDissolveRenderer.shared?.prepare(snapshot) else {
                DispatchQueue.main.async { [weak self] in self?.fallBack() }
                stopLink()
                return
            }
            lock.lock()
            guard !pacing.finished, link != nil else { lock.unlock(); return }
            draw = prepared
        }
        guard let draw, let time = pacing.submit(now: now, duration: plan.duration) else {
            lock.unlock()
            stopLink()
            return
        }
        let announce = !pacing.presented
        lock.unlock()

        let presented: (() -> Void)? = announce ? { [weak self] in self?.signal(.presented) } : nil
        draw.submit(to: view, uniforms: plan.frame(at: time).values, instances: plan.instances, presented: presented) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pacing.complete()
            self.lock.unlock()
        }
    }

    private func stopLink() {
        lock.lock()
        let link = self.link
        self.link = nil
        lock.unlock()
        link?.stop()
    }

    private func fallBack() {
        guard !finished else { return }
        view.hideRenderer()
        view.fade(0.2) { [weak self] in self?.finish() }
    }

    private func finish() {
        lock.lock()
        let first = pacing.finish()
        lock.unlock()
        guard first else { return }
        displayOptions?.cancel()
        displayOptions = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        view.surface.removeFromSuperlayer()
        if ThemeDissolveRun.active[windowID] === self {
            ThemeDissolveRun.active[windowID] = nil
        }
        stopLink()
    }
}

public enum ThemeDissolve {
    public static var style = ThemeDissolveStyle()

    public static var isAvailable: Bool {
        #if arch(arm64)
        return !Platform.current.accessibility.reduceMotion && LoomSnapshotPipeline.available
        #else
        return false
        #endif
    }

    @discardableResult
    public static func cancel(in window: MacSnapshotWindow) -> Bool {
        assert(Thread.isMainThread)
        return ThemeDissolveRun.cancel(in: window)
    }

    @discardableResult
    public static func start(in window: MacSnapshotWindow, snapshot: LoomTextureSource, intoDark: Bool, bubbled: Bool? = nil) -> Bool {
        return ThemeDissolveRun.begin(in: window, snapshot: snapshot, style: style, intoDark: intoDark, bubbled: bubbled)
    }

    public static func cover(in window: MacSnapshotWindow, snapshot: LoomTextureSource) -> ThemeDissolveCover? {
        assert(Thread.isMainThread)
        let image = ThemeDissolveRun.alignedSnapshot(snapshot, for: window) ?? snapshot
        guard let run = ThemeDissolveRun.make(in: window, snapshot: image, style: .radialFromCenter, intoDark: true, bubbled: nil), run.cover(window) else { return nil }
        return ThemeDissolveCover(window: window, run: run)
    }
}

public final class ThemeDissolveCover {
    private weak var window: MacSnapshotWindow?
    private let run: ThemeDissolveRun
    private var revealed = false

    fileprivate init(window: MacSnapshotWindow, run: ThemeDissolveRun) {
        self.window = window
        self.run = run
    }

    deinit {
        if !revealed {
            run.view.surface.removeFromSuperlayer()
        }
    }

    public func reveal() {
        assert(Thread.isMainThread)
        guard !revealed else {
            return
        }
        revealed = true
        guard let window, run.view.surface.superlayer != nil else {
            run.view.surface.removeFromSuperlayer()
            return
        }
        if !run.start(in: window) {
            run.fadeCover()
        }
    }
}
