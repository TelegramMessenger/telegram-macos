import Cocoa
import PlatformServices
import WidgetSandbox
import TwidgetRenderer
@testable import HTMLBubbles

extension LiteHTMLWidgetRenderer: ScheduledRenderer {}

extension LiteHTMLWidgetRenderer: Renderer {
    public func evaluate(_ script: String, completion: @escaping (String?) -> Void) {
        completion(nil)
    }

    public func snapshot(completion: @escaping (NSImage?) -> Void) {
        completion(snapshot())
    }
}

extension LiteHTMLWidgetRenderer: TwidgetRendering {
    public var selectionColor: PlatformColor {
        get { PlatformColor(textSelectionColor) }
        set { textSelectionColor = newValue.nsColor }
    }

    public var colorMatrix: [Double]? {
        get { nil }
        set {}
    }

    public var stats: (frames: Int, update: Double, draw: Double, composited: Int) {
        return (layoutCount, layoutMilliseconds, drawMilliseconds, compositedCount)
    }

    public func captureSnapshot() -> (snapshot: AnyObject, bytes: Int)? {
        return snapshot().flatMap { HTMLTwidgetSnapshot.capture($0) }
    }
}

enum InProcessRendering {
    static func install() {
        TwidgetRemoteRendering.inProcessFactory = { theme, width in
            LiteHTMLWidgetRenderer(theme: theme, width: width, selectsTextByDefault: true)
        }
    }
}
