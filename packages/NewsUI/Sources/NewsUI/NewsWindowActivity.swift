import PlatformServices

final class NewsWindowActivity {
    private weak var window: AnyObject?
    private var watch: PlatformWindowWatch?

    init(_ window: AnyObject) {
        self.window = window
    }

    var isVisible: Bool { state.isVisible }

    var isReading: Bool {
        let state = self.state
        return Platform.current.application.isActive && state.isKey && state.isVisible
    }

    func observe(focus: @escaping () -> Void, occlusion: @escaping () -> Void) {
        let watch = PlatformWindowWatch([.focus, .occlusion]) { $0 == .focus ? focus() : occlusion() }
        watch.watch(window)
        self.watch = watch
    }

    private var state: PlatformWindowState {
        window.map(Platform.current.application.windowState) ?? PlatformWindowState()
    }
}
