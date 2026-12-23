import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme

class ChatHistoryPins {
    private(set) weak var list: ChatLoomHistoryList?
    private(set) var screen: LoomEmbeddedScreen?
    private(set) var isHeld = false
    private var published: [String: Value] = [:]
    var mount: ((LoomView) -> Void)?

    init(list: ChatLoomHistoryList) { self.list = list }

    deinit { screen?.view.removeFromSuperview() }

    func update() {}
    func perform(_: String, _: [Value]) {}

    func layout() {
        guard let view = screen?.view, let history = list?.view, let parent = view.superview else { return }
        let frame = history.convert(history.bounds, to: parent)
        guard view.frame != frame else { return }
        view.frame = frame
        update()
    }

    func hold() {
        isHeld = true
        screen?.view.holdRowPins()
    }

    func release(_ policy: LoomRowMotion.Policy?) {
        isHeld = false
        screen?.view.releaseRowPins(duration: policy?.duration ?? 0, timing: (policy ?? .chatHistory).timing)
    }

    func changed(_ name: String, _ value: Value) -> Bool {
        guard published[name] != value else { return false }
        published[name] = value
        return true
    }

    func publish(_ name: String, _ value: Value) {
        if let view = screen?.view, changed(name, value) { view.publish(name, value) }
    }

    func open(_ id: String, context: AnyObject?, isDark: Bool, images: LoomImageSource?, media: LoomNativeControlFactory? = nil, layers: LoomHostedLayerFactory? = nil) -> LoomEmbeddedScreen? {
        guard let list, list.view.superview != nil else { return nil }
        let appearance: LoomTheme = isDark ? .dark : .light
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment { LoomUIContext(theme: appearance, localize: { $0 }) }
        guard let screen = LoomEmbeddedScreen(.bundled(id: id, bundle: .module), environment: environment, account: context, frame: list.view.bounds, images: images,
                                              media: media, layers: layers, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false) else { return nil }
        self.screen = screen
        screen.forwardScroll(to: list.root)
        screen.onEvent = { [weak self] in self?.perform($0, $1) }
        screen.view.autoresizingMask = []
        screen.view.passesThroughNonInteractive = true
        mount?(screen.view)
        list.root.followViewportSlides(screen.view)
        screen.view.pinRows(to: list.root)
        layout()
        return screen
    }
}
