import PlatformServices

public final class CallVideoWindow: CallVideo {
    private var present: ((PlatformImage?) -> Void)?
    private var visible = false
    private var lastImage: PlatformImage?
    private var watch: PlatformWindowWatch?

    init(present: @escaping (PlatformImage?) -> Void) {
        self.present = present
        super.init()
    }

    public convenience init(window: AnyObject, present: @escaping (PlatformImage?) -> Void) {
        self.init(present: present)
        let observer = PlatformWindowWatch([.occlusion, .minimization, .close]) { [weak self] event in
            guard let self, let watch = self.watch else { return }
            if event == .close { self.close() } else { self.update(watch.state) }
        }
        watch = observer
        observer.watch(window)
        update(observer.state)
    }

    func update(_ state: PlatformWindowState) {
        let shown = state.isVisible && !state.isMinimized
        guard present != nil, shown != visible else { return }
        visible = shown
        if shown, let lastImage { present?(lastImage) }
    }

    public var wantsFrames: Bool {
        visible && !isPaused && (watch == nil || watch?.window != nil)
    }

    public func display(_ frame: CallVideoFrame, pixels: CallVideoFrame.Pixels) {
        guard wantsFrames, let image = frame.render(pixels) else { return }
        lastImage = image
        videoMetrics = frame.metrics
        guard wantsFrames, lastImage == image else { return }
        present?(image)
        notifyFirstFrameIfReady()
    }

    public func close() {
        let clear = present
        present = nil
        visible = false
        watch?.watch(nil)
        watch = nil
        lastImage = nil
        videoMetrics = nil
        clear?(nil)
    }
}
