import PlatformServices

public final class CallVideoWindow: CallVideo {
    public typealias Subscribe = (@escaping (CallVideoFrame, CallVideoFrame.Pixels) -> Void) -> () -> Void
    private var subscribe: Subscribe?
    private let subscription = CallVideoSubscription()
    private var present: ((PlatformImage?) -> Void)?
    private var visible = false
    private var lastImage: PlatformImage?
    private var watch: PlatformWindowWatch?

    public override var isPaused: Bool {
        didSet { if oldValue != isPaused { updateSubscription() } }
    }

    public init(window: AnyObject, subscribe: Subscribe? = nil, present: @escaping (PlatformImage?) -> Void) {
        self.subscribe = subscribe
        self.present = present
        super.init()
        let observer = PlatformWindowWatch([.occlusion, .minimization, .close]) { [weak self] event in
            guard let self, let watch = self.watch else { return }
            if event == .close { self.close() } else { self.update(watch.state) }
        }
        watch = observer
        observer.watch(window)
        update(observer.state)
    }

    private func update(_ state: PlatformWindowState) {
        let shown = state.showsCallVideo
        guard present != nil, shown != visible else { return }
        visible = shown
        if shown, let lastImage { present?(lastImage) }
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
        guard watch?.window != nil else {
            close()
            return
        }
        guard wantsFrames, let image = frame.render(pixels) else { return }
        lastImage = image
        videoMetrics = frame.metrics
        guard wantsFrames, lastImage == image else { return }
        present?(image)
        notifyFirstFrameIfReady()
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

    public func cancel() {
        let stop = cancellation
        cancellation = nil
        stop?()
    }
}
