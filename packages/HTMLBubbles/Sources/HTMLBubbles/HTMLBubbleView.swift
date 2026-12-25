import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import TelegramTheme
import Localization

protocol HTMLBubbleRendererOwner: AnyObject {
    func refreshRenderer()
}

protocol HTMLBubbleRenderMount: HTMLBubbleRendererOwner {
    var state: HTMLBubbleState? { get }
    var widgetHostView: LoomView { get }
    func releaseRenderer(snapshot: HTMLTwidgetSnapshot?)
}

extension HTMLBubbleRenderMount {
    var isWidgetHostDisplayed: Bool {
        widgetHostView.window != nil && !widgetHostView.isHiddenOrHasHiddenAncestor
    }
}

extension LoomView {
    var isWidgetExposed: Bool {
        guard let window = hostWindow, Platform.current.application.windowState(window).isVisible else { return false }
        return !exposedBounds.isEmpty
    }
}

public enum HTMLBubbleView {
    private static let source = LoomScreenSource.bundled(id: "chat.html.bubble", bundle: .module)
    private static let metrics = (try? source.bundledDocument())?.state
    public static let scrollIndicatorInset = metric("scrollInset")
    static let statsHeight = metric("statsHeight")
    static let placeholderHeight = metric("placeholderHeight")
    static let twidgetReleased = Notification.Name("HTMLBubbleView.twidgetReleased")

    private static func metric(_ name: String) -> CGFloat {
        CGFloat(metrics?.first { $0.name == name }?.initial.asFiniteDouble ?? 0)
    }

    private static let environment = LoomUIEnvironment {
        LoomUIContext(theme: presentation.colors.isDark ? .dark : .light, localize: _NSLocalizedString)
    }

    static func makeScreen(frame: CGRect, placeholder: Bool, directRenderer: Bool = false, media: LoomNativeControlFactory? = nil) -> LoomEmbeddedScreen? {
        LoomEmbeddedScreen(source, environment: environment, account: nil, frame: frame,
                           state: ["placeholder": .bool(placeholder), "directRenderer": .bool(directRenderer), "runs": .bool(HTMLWidgetSystem.runsWidgets)], media: media, rendersInitially: placeholder)
    }
}

final class HTMLSnapshotLayer: LoomLayerProvider {
    let nativeContent: LoomHostLayer = SimpleLayer()
    var image: HTMLTwidgetSnapshot? {
        didSet {
            guard image !== oldValue else { return }
            HTMLWidgetSystem.show(image, in: self)
        }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
}
