import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext

final class EntertainmentHostedPageControl: LoomNativeControl {
    private let container: EntertainmentHostedPageView

    var view: NSView { container }

    var followsAncestorMotion: Bool { true }

    init(hosting hosted: NSView) {
        self.container = EntertainmentHostedPageView(hosted: hosted)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class EntertainmentHostedPageView: NSView {
    private var horizontalGesture: Bool?

    init(hosted: NSView) {
        super.init(frame: hosted.frame)
        wantsLayer = true
        hosted.frame = bounds
        addSubview(hosted)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        return true
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        for subview in subviews {
            subview.frame = bounds
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let deltaX = event.scrollingDeltaX
        let deltaY = event.scrollingDeltaY
        let isDiscrete = event.phase.isEmpty && event.momentumPhase.isEmpty
        if isDiscrete {
            horizontalGesture = nil
        } else if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            horizontalGesture = nil
        }
        if horizontalGesture == nil, deltaX != 0 || deltaY != 0 {
            horizontalGesture = abs(deltaX) > abs(deltaY)
        }
        let swallows = horizontalGesture == true
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) || event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
            horizontalGesture = nil
        }
        if swallows {
            return
        }
        super.scrollWheel(with: event)
    }

    override func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: subviews)
    }
}

func EntertainmentPanelLoomController(context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil, libraries: LoomLibraries, layers: LoomHostedLayerFactory? = nil, state: [String: Value] = [:], page: @escaping (String) -> LoomNativeControl?) -> LoomScreenController? {
    guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let media: LoomNativeControlFactory = { element, _ in
        let name = element.style.image
        guard name.hasPrefix(EntertainmentPanelLoomLibrary.pagePrefix) else { return nil }
        return page(String(name.dropFirst(EntertainmentPanelLoomLibrary.pagePrefix.count)))
    }
    return LoomScreens.make(.bundled(id: "entertainment.panel", bundle: .module), environment: environment, account: context, state: state, libraries: libraries, media: media, layers: layers) as? LoomScreenController
}
