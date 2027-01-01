import Foundation
import InputDataUI
import LoomApp
import LoomCore
import LoomUI
import ModelPreviewCore
import PlatformServices

public final class ModelPreviewBubbleView {
    private static let source = LoomScreenSource.bundled(id: "model.preview.bubble", bundle: .module)
    private static let snapshotPrefix = "modelpreview:snapshot:"
    private static weak var live: ModelPreviewBubbleView?

    public var openHandler: (() -> Void)?, fetchHandler: (() -> Void)?, fallbackHandler: (() -> Void)?

    private let store: ModelPreviewStore
    private(set) var screen: LoomEmbeddedScreen!
    public var view: any LoomPageView { screen.platformView }
    private var snapshot: LoomPixelImage?
    private var snapshotRevision = 0
    private var source: ModelPreviewSource?
    private var model: ModelPreviewModel?
    private var scene: ModelPreviewScene? { model?.content as? ModelPreviewScene }
    private var failed = false, isDark = false
    private var isLoading: Bool { source != nil && model == nil && !failed }
    private var isLive: Bool { Self.live === self && model != nil }
    private var task: Progress?, smartTap: PlatformObservation?
    private var renderedSize: CGSize = .zero

    public init(store: ModelPreviewStore = .shared) {
        self.store = store
        let images = LoomChainedImageSource(.prefix(Self.snapshotPrefix), fallback: nil) { [weak self] name, _, _, _, update in
            update(self.flatMap { name == Self.snapshotPrefix + "\($0.snapshotRevision)" ? $0.snapshot : nil }, false)
            return nil
        }
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        screen = LoomEmbeddedScreen(Self.source, environment: environment, account: nil, frame: .zero, images: images,
                                    automaticallyUpdatesAppearance: false, prefetchImages: false)
        view.autoresizingMask = []
        screen.onEvent = { [weak self] name, arguments in
            switch name {
            case "entered": self?.enter()
            case "left": self?.leave(arguments.first ?? .null)
            case "tap" where (Platform.current.input.currentEvent?.clickCount ?? 1) < 2: self?.tap()
            default: break
            }
        }
        view.onFrameSizeChange = { [weak self] _, _ in self?.layout() }
        view.onWindowChange = { [weak self] change in
            if case .attachment = change { self?.windowChanged() }
        }
        view.onHostScrollWheel = { [weak self] event in
            guard let self else { return false }
            if self.isLive, let wheel = event.platformEvent, !wheel.modifiers.isDisjoint(with: [.command, .option]) {
                return self.screen.handle("wheel", [.double(Double(wheel.scrollingDeltaY)), .bool(wheel.hasPreciseScrollingDeltas)])
            }
            self.view.nextResponder?.scrollWheel(with: event)
            return true
        }
    }

    deinit {
        task?.cancel()
        smartTap?.cancel()
    }

    public func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: PlatformColor, foregroundColor: PlatformColor, isDark: Bool) {
        screen.set("fill", .string(backgroundColor.loomSRGBHex))
        screen.set("ink", .string(foregroundColor.loomSRGBHex))

        let themeChanged = self.isDark != isDark
        self.isDark = isDark
        screen.set("dark", .bool(isDark))

        let source = path.map { ModelPreviewSource(path: $0, fileName: fileName, mimeType: mimeType) }
        if source != self.source {
            reset()
            self.source = source
            requestSnapshot()
        } else if themeChanged, source != nil, !isLive {
            requestSnapshot()
        }
        publishState()
    }

    private func reset() {
        task?.cancel()
        task = nil
        failed = false
        model = nil
        renderedSize = .zero
        screen.handle("renew", [name(nil)])
    }

    private func name(_ image: PlatformModelSnapshot?) -> Value {
        snapshot = image.map { $0.image as! LoomPixelImage }
        snapshotRevision += 1
        return .string(image == nil ? "" : Self.snapshotPrefix + "\(snapshotRevision)")
    }

    private func publishState() {
        screen.set("failed", .bool(failed))
        screen.set("model", model.flatMap { model in scene?.opened(radius: model.radius) } ?? .null)
    }

    private func requestSnapshot() {
        let frame = view.frame
        guard let source = source, frame.width >= 1, frame.height >= 1, let window = view.hostWindow else {
            return
        }
        let size = frame.size
        task?.cancel()
        renderedSize = size
        task = store.renderPreview(source, size: size, scale: window.backingScaleFactor, isDark: isDark, completion: { [weak self] model, image, isFinal in
            guard let self = self, self.source == source else {
                return
            }
            self.task = nil
            self.failed = model == nil && isFinal
            if let model = model {
                if !self.isLive { self.screen.handle("renew", [self.name(image)]) }
                self.model = model
            }
            self.publishState()
        })
    }

    private func layout() {
        if source != nil, !isLive, renderedSize != view.frame.size, !failed {
            requestSnapshot()
        }
    }

    private func windowChanged() {
        if view.hostWindow == nil {
            task?.cancel()
            task = nil
            screen.handle("leave")
            if isLoading {
                renderedSize = .zero
            }
        } else if source != nil, !failed, snapshot == nil || renderedSize != view.frame.size {
            requestSnapshot()
        }
    }

    private func enter() {
        if Self.live !== self { Self.live?.screen.handle("leave") }
        Self.live = self
        smartTap = smartTap ?? Platform.current.input.monitorLocal(mask: 1 << 32) { [weak self] event in
            if let self, self.isLive, event.hostWindow?.host(at: event.locationInWindow)?.isWithin(self.view) == true { self.screen.handle("reset") }
            return event
        }
        if isLoading, task == nil { requestSnapshot() }
    }

    private func leave(_ orbit: Value) {
        if Self.live === self { Self.live = nil }
        smartTap?.cancel()
        smartTap = nil
        let size = view.bounds.size
        guard orbit != .null, size.width > 0, size.height > 0, let model else { return }
        screen.set("snapshot", name(scene?.picture(radius: model.radius, ["orbit": orbit, "dark": .bool(isDark)], size: size, scale: view.hostWindow?.backingScaleFactor ?? 1)))
    }

    private func tap() {
        if source == nil {
            fetchHandler?()
        } else if failed {
            fallbackHandler?()
        } else if scene != nil {
            openHandler?()
        }
    }
}
