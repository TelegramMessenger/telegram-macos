import Cocoa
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
    public var colorMatrix: [Double]? {
        get { nil }
        set {}
    }

    public var resizeHint: TwidgetResizeHint? {
        return lastResizeDiff.map {
            TwidgetResizeHint(oldHeight: $0.oldHeight, newHeight: $0.newHeight, resize: HTMLTwidgetResize(unchangedTop: $0.unchangedTop, unchangedBottom: $0.unchangedBottom, pointerFrom: $0.pointerFrom, pointerTo: $0.pointerTo, keepsBottom: $0.keepsBottom))
        }
    }

    public var stats: (frames: Int, update: Double, draw: Double, composited: Int) {
        return (layoutCount, layoutMilliseconds, drawMilliseconds, compositedCount)
    }

    public func captureSnapshot() -> (snapshot: AnyObject, bytes: Int)? {
        return HTMLTwidgetSnapshot.capture(view)
    }
}

enum InProcessRendering {
    static func install() {
        TwidgetRemoteRendering.inProcessFactory = { theme, width in
            LiteHTMLWidgetRenderer(theme: theme, width: width, selectsTextByDefault: true)
        }
    }
}
