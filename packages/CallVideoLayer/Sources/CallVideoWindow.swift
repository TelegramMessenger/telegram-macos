import PlatformServices

public final class CallVideoWindow: CallVideo {
    public typealias Subscribe = (@escaping (CallVideoFrame, CallVideoFrame.Pixels) -> Void) -> () -> Void
    private var subscribe: Subscribe?
    private let subscription = CallVideoSubscription()
    private var present: ((PlatformImage?) -> Void)?
    private var visible = false
    private var lastImage: PlatformImage?
    private var pendingImage: PlatformImage?
    private var viewport: CallVideoViewport?
    private var watch: PlatformWindowWatch?

    public override var isPaused: Bool {
        didSet {
            guard oldValue != isPaused else { return }
            if pendingImage != nil, wantsFrames { show() }
            updateSubscription()
        }
    }

    public init(window: AnyObject, subscribe: Subscribe? = nil, present: @escaping (PlatformImage?) -> Void) {
        self.subscribe = subscribe
        self.present = present
        super.init()
        observe(window)
    }

    public func move(to window: AnyObject, viewport: CallVideoViewport? = nil, present: @escaping (PlatformImage?) -> Void) {
        guard let clear = self.present else { return }
        watch?.watch(nil)
        watch = nil
        visible = false
        self.present = present
        self.viewport = viewport
        clear(nil)
        guard self.present != nil, watch == nil else { return }
        observe(window)
    }

    private func observe(_ window: AnyObject) {
        let observer = PlatformWindowWatch([.occlusion, .minimization, .close]) { [weak self] event in
            guard let self, let watch = self.watch else { return }
            if event == .close { self.close() } else { self.update(watch.state) }
        }
        watch = observer
        observer.watch(window)
        guard watch === observer else { return }
        if !observer.state.showsCallVideo { subscription.stop() }
        update(observer.state)
    }

    public func resize(to viewport: CallVideoViewport?) {
        guard self.viewport != viewport else { return }
        self.viewport = viewport
        if visible { show() }
    }

    private func show() {
        let next = wantsFrames ? pendingImage : nil
        guard let image = next ?? lastImage else { return }
        let result: PlatformImage
        if let viewport {
            guard let scaled = viewport.render(image) else { return }
            result = scaled
        } else {
            result = image
        }
        if next != nil {
            lastImage = image
            pendingImage = nil
        }
        present?(result)
        if next != nil { notifyFirstFrameIfReady() }
    }

    private func update(_ state: PlatformWindowState) {
        let shown = state.showsCallVideo
        guard present != nil, shown != visible else { return }
        visible = shown
        if shown { show() }
        updateSubscription()
    }

    private func updateSubscription() {
        guard wantsFrames, let subscribe else {
            subscription.stop()
            return
        }
        subscription.start({ update in
            subscribe { frame, pixels in update((frame, pixels)) }
        }, receive: { [weak self] pair in self?.display(pair.0, pixels: pair.1) })
    }

    public var wantsFrames: Bool {
        visible && !isPaused && watch?.window != nil
    }

    public func display(_ frame: CallVideoFrame, pixels: CallVideoFrame.Pixels) {
        guard let watch else { return }
        guard watch.window != nil else {
            close()
            return
        }
        guard wantsFrames, let image = frame.render(pixels) else { return }
        pendingImage = image
        videoMetrics = frame.metrics
        if pendingImage != nil, wantsFrames { show() }
    }

    public func close() {
        guard let clear = present else { return }
        present = nil
        visible = false
        subscribe = nil
        subscription.stop()
        watch?.watch(nil)
        watch = nil
        lastImage = nil
        pendingImage = nil
        videoMetrics = nil
        clear(nil)
    }
}

extension PlatformWindowState {
    var showsCallVideo: Bool { isVisible && !isMinimized }
}

public final class CallWindowTransition {
    private var cancellation: (() -> Void)?

    private init(cancel: @escaping () -> Void) {
        cancellation = cancel
    }

    @discardableResult
    public static func begin(animate: (@escaping () -> Void) -> Void, cancel: @escaping () -> Void,
                             completion: @escaping () -> Void) -> CallWindowTransition? {
        let transition = CallWindowTransition(cancel: cancel)
        animate {
            guard transition.cancellation != nil else { return }
            transition.cancellation = nil
            completion()
        }
        return transition.cancellation == nil ? nil : transition
    }

    public static func dismiss(animate: (@escaping () -> Void) -> Void, follow: () -> Void,
                               hide: () -> Void, completion: @escaping () -> Void) {
        var hidden = false
        var finished = false
        animate {
            guard !finished else { return }
            finished = true
            if hidden { completion() }
        }
        if !finished { follow() }
        hide()
        hidden = true
        if finished { completion() }
    }

    public func cancel() {
        let stop = cancellation
        cancellation = nil
        stop?()
    }
}
