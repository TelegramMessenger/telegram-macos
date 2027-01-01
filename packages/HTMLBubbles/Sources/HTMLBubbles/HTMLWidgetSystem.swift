import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import WidgetSandbox

enum HTMLWidgetSystem {
    static var runsWidgets: Bool {
        #if canImport(WebKit) && !LOOM_PORTABLE
        true
        #else
        false
        #endif
    }

    static var webKitPool: (ready: Int, reused: Int) {
        #if canImport(WebKit) && !LOOM_PORTABLE
        (RendererPool.shared.count, RendererPool.shared.recycled)
        #else
        (0, 0)
        #endif
    }

    static func prepareWebKitPool(width: CGFloat, theme: String) {
        #if canImport(WebKit) && !LOOM_PORTABLE
        RendererPool.shared.width = width
        RendererPool.shared.theme = theme
        RendererPool.shared.targetSize = 2
        #endif
    }

    static func guest(_ screen: LoomEmbeddedScreen?, frame: CGRect) -> WidgetSandbox.PlatformView {
        #if canImport(WebKit) && !LOOM_PORTABLE
        screen?.platformView ?? LoomHostView(frame: frame)
        #else
        WidgetSandbox.PlatformView(frame: frame)
        #endif
    }

    static func mounted(_ guest: WidgetSandbox.PlatformView?) -> LoomHost? {
        guest as AnyObject? as? LoomHost
    }

    static func fit(_ view: any LoomPageView, to viewport: CGSize) {
        #if canImport(WebKit) && !LOOM_PORTABLE
        view.setBoundsSize(viewport)
        #endif
    }

    static func show(_ snapshot: HTMLTwidgetSnapshot?, in slot: HTMLSnapshotLayer) {
        #if canImport(WebKit) && !LOOM_PORTABLE
        if let snapshot { snapshot.install(in: slot.layer) } else { slot.layer.sublayers = nil }
        #endif
    }

    static func wheelTarget(in guest: LoomHost?, at point: CGPoint) -> AnyObject? {
        #if canImport(WebKit) && !LOOM_PORTABLE
        guard let host = guest?.appKitView, let parent = host.superview else { return nil }
        return host.hitTest(parent.point(point, fromHost: nil))
        #else
        nil
        #endif
    }
}
