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
        guard let window, Platform.current.application.windowState(window).isVisible else { return false }
        if let clip = enclosingScrollView?.contentView { return bounds.intersects(convert(clip.bounds, from: clip)) }
        return !exposedBounds.isEmpty
    }

    func observeWidgetScroll(_ changed: @escaping () -> Void) -> [NSObjectProtocol] {
        guard let clip = enclosingScrollView?.contentView else { return [] }
        let center = NotificationCenter.default
        return [center.addObserver(forName: Self.boundsDidChangeNotification, object: clip, queue: nil) { _ in changed() }]
            + (clip.documentView.map { [center.addObserver(forName: Self.frameDidChangeNotification, object: $0, queue: nil) { _ in changed() }] } ?? [])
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
                           state: ["placeholder": .bool(placeholder), "directRenderer": .bool(directRenderer)], media: media, rendersInitially: placeholder)
    }
}

final class HTMLSnapshotLayer: LoomLayerProvider {
    let nativeContent: LoomHostLayer = SimpleLayer()
    var image: HTMLTwidgetSnapshot? {
        didSet {
            guard image !== oldValue else { return }
            if let image { image.install(in: layer) } else { layer.sublayers = nil }
        }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
}
