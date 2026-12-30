import LoomCore
import LoomUI
import SceneSimulation
import Foundation
import InputDataUI
import PlatformServices

final class ThemeDissolveRun {
    private static var active: [ObjectIdentifier: ThemeDissolveRun] = [:]
    fileprivate static let documentID = "scene.theme.dissolve"
    static let longestWait = 1.5

    let host: LoomLayerHost
    private let images = LoomSnapshotImages()
    private let snapshot: LoomPixelImage
    private let windowID: ObjectIdentifier
    private var link: LoomFrameLink?
    private var tickedAt: Double?, waited = 0.0
    private var started = false
    private var finished = false
    private var displayOptions: PlatformObservation?
    private var observers: [NSObjectProtocol] = []

    init?(window: PlatformWindow, contentView: PlatformHost, image: LoomPixelImage, intoDark: Bool, bubbled: Bool?, radial: Bool) {
        windowID = ObjectIdentifier(window)
        snapshot = image
        images.set(image, for: "snapshot")
        let size = contentView.bounds.size
        let state: [String: Value] = ["width": .double(Double(size.width)), "height": .double(Double(size.height)), "image": .string("snapshot"),
                                      "mirrored": .bool(bubbled ?? !intoDark), "radial": .bool(radial)]
        guard let host = SceneOverlay.host(Self.documentID, state: state, in: contentView, scale: window.backingScaleFactor, images: images) else { return nil }
        self.host = host
        host.onEmit = { [weak self] name, _ in
            if name == "finished" { self?.finish() }
        }
    }

    static func cancel(in window: PlatformWindow) -> Bool {
        guard let run = active[ObjectIdentifier(window)] else { return false }
        run.finish()
        return true
    }

    fileprivate static func begin(in window: PlatformWindow, snapshot: LoomPixelImage, intoDark: Bool, bubbled: Bool?) -> Bool {
        assert(Thread.isMainThread)
        guard let aligned = alignedSnapshot(snapshot, for: window), let run = make(in: window, snapshot: aligned, intoDark: intoDark, bubbled: bubbled, radial: false) else { return false }
        return run.start(in: window)
    }

    fileprivate static func make(in window: PlatformWindow, snapshot: LoomPixelImage, intoDark: Bool, bubbled: Bool?, radial: Bool) -> ThemeDissolveRun? {
        guard ThemeDissolve.isAvailable, let contentView = window.contentHost, !contentView.bounds.isEmpty else { return nil }
        return ThemeDissolveRun(window: window, contentView: contentView, image: snapshot, intoDark: intoDark, bubbled: bubbled, radial: radial)
    }

    static func alignedSnapshot(_ snapshot: LoomPixelImage, for window: PlatformWindow) -> LoomPixelImage? {
        guard let contentView = window.contentHost, !contentView.bounds.isEmpty, !contentView.frame.isEmpty else { return nil }
        guard let crop = [window.backingScaleFactor, 1].lazy.compactMap({ SnapshotCrop.resolve(pixels: CGSize(width: snapshot.width, height: snapshot.height),
            content: contentView.frame.size, windowHeight: window.frame.height, scale: $0) }).first else { return nil }
        switch crop {
        case .unchanged: return snapshot
        case let .region(rect): return snapshot.cropping(to: rect)
        }
    }

    fileprivate func start(in window: PlatformWindow) -> Bool {
        assert(Thread.isMainThread)
        guard !Platform.current.accessibility.reduceMotion, let contentView = window.contentHost,
              Self.alignedSnapshot(snapshot, for: window) != nil else { return false }
        _ = Self.cancel(in: window)
        attach(to: contentView, in: window)
        reveal()
        return true
    }

    fileprivate func cover(_ window: PlatformWindow) -> Bool {
        guard let contentView = window.contentHost else { return false }
        return Hosts.current.overlay(host.layer, on: contentView)
    }

    func attach(to contentView: PlatformHost, in window: PlatformWindow) {
        if host.layer.superlayer == nil { _ = Hosts.current.overlay(host.layer, on: contentView) }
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
    }

    func reveal() {
        link = LoomScreenFrames.shared.link(maxFps: 0) { [weak self] _ in self?.tick() }
        tick()
    }

    fileprivate func fade() {
        link = nil
        guard host.handle("fade") else { return finish() }
        host.updateNow()
    }

    func displayOptionsChanged(reduceMotion: Bool) {
        if reduceMotion { finish() }
    }

    private func tick() {
        guard !finished, !started else { return }
        let now = PlatformClock.now
        waited += min(now - (tickedAt ?? now), 0.05)
        tickedAt = now
        if host.shownShaderFrames(id: "effect") > 0 {
            started = true
            link = nil
            _ = host.handle("start", [.double(now)])
            host.updateNow()
        } else if waited > Self.longestWait {
            fade()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        link = nil
        host.onEmit = nil
        displayOptions?.cancel()
        displayOptions = nil
        observers.forEach(NotificationCenter.default.removeObserver(_:))
        observers.removeAll()
        host.layer.removeFromSuperlayer()
        if ThemeDissolveRun.active[windowID] === self {
            ThemeDissolveRun.active[windowID] = nil
        }
    }
}

public enum ThemeDissolve {
    private static let motion = LoomKeyframePlayer(bundled: "scene.theme.fade", bundle: .module)
    public static var isAvailable: Bool { SceneOverlay.isAvailable }

    static func picture(of window: PlatformWindow) -> LoomPixelImage? {
        window.isExposed && window.windowNumber > 0 ? Hosts.current.windowImage(of: window) : nil
    }

    public static func prepare(in window: PlatformWindow, animated: Bool, intoDark: Bool, bubbled: Bool?) -> (() -> Void)? {
        let interrupted = cancel(in: window)
        guard animated, !interrupted, LoomSkinHost.token("themeDissolve", screen: ThemeDissolveRun.documentID) != 0, let content = window.contentHost as? LoomPlatformView, let snapshot = picture(of: window) else { return nil }
        return {
            guard !start(in: window, snapshot: snapshot, intoDark: intoDark, bubbled: bubbled) else { return }
            let cover = LoomPresentationHost(frame: CGRect(origin: .zero, size: window.frame.size))
            cover.layer?.contents = snapshot
            content.addSubview(cover)
            motion.play("uncover", [], [.hold("cover", on: cover.layer)]) { [weak cover] in cover?.removeFromSuperview() }
        }
    }

    @discardableResult
    public static func cancel(in window: PlatformWindow) -> Bool {
        assert(Thread.isMainThread)
        return ThemeDissolveRun.cancel(in: window)
    }

    @discardableResult
    public static func start(in window: PlatformWindow, snapshot: LoomPixelImage, intoDark: Bool, bubbled: Bool? = nil) -> Bool {
        return ThemeDissolveRun.begin(in: window, snapshot: snapshot, intoDark: intoDark, bubbled: bubbled)
    }

    public static func cover(in window: PlatformWindow, snapshot: LoomPixelImage) -> ThemeDissolveCover? {
        assert(Thread.isMainThread)
        let image = ThemeDissolveRun.alignedSnapshot(snapshot, for: window) ?? snapshot
        guard let run = ThemeDissolveRun.make(in: window, snapshot: image, intoDark: true, bubbled: nil, radial: true), run.cover(window) else { return nil }
        return ThemeDissolveCover(window: window, run: run)
    }
}

public final class ThemeDissolveCover {
    private weak var window: PlatformWindow?
    private let run: ThemeDissolveRun
    private var revealed = false

    fileprivate init(window: PlatformWindow, run: ThemeDissolveRun) {
        self.window = window
        self.run = run
    }

    deinit {
        if !revealed { run.host.layer.removeFromSuperlayer() }
    }

    public func reveal() {
        assert(Thread.isMainThread)
        guard !revealed else { return }
        revealed = true
        guard let window, run.host.layer.superlayer != nil else { return run.host.layer.removeFromSuperlayer() }
        if !run.start(in: window) { run.fade() }
    }
}
