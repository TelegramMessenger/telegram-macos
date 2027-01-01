import Foundation
import HostedRows; import InputDataUI
import LoomApp
import LoomUI
import LoomWidgets

protocol ChatSurfaceRow: HostedRowItem {
    func surface(key: Int) -> Value?
    func surfaceControl(release: @escaping () -> Void, key: Int, in history: any LoomPageView) -> LoomNativeControl?
}

class ChatSurfaceControl: LoomHostedControl, LoomSceneProjectedControl {
    static let sourcePrefix = "chatsurface:"
    let projectedView: any LoomPageView

    init(_ view: any LoomPageView) {
        projectedView = view
        super.init(view)
    }

    static func record(key: Int, view: any LoomPageView, frame: CGRect, extra: [String: Value] = [:]) -> Value {
        let source = "\(sourcePrefix)\(key):\(UInt(bitPattern: ObjectIdentifier(view).hashValue))"
        return .record(LoomRecord(["kind": "surface", "source": .string(source), "x": .double(frame.minX), "y": .double(frame.minY),
                                   "w": .double(frame.width), "h": .double(frame.height)].merging(extra) { _, extra in extra }))
    }
}

final class ChatWidgetSurfaceControl: ChatSurfaceControl, LoomNativePlaybackControl {
    private let container = LoomWidgetHostView()
    private let session: LoomWidgetSession

    init(_ session: LoomWidgetSession, item: ChatCompactLoomWidgetItem, release: @escaping () -> Void, key: Int, in history: any LoomPageView) {
        self.session = session
        let view = session.makeView(width: item.contentSize.width)
        super.init(view)
        let interaction = item.chatInteraction
        container.returnToInput = { [weak interaction] in interaction?.focusInputField() }
        container.captureHint = L.plugins.pressEscToExit
        container.released = release
        container.focusMoved = { [weak history] in _ = history?.dispatch("widgetFocus", [.int(key), .bool($0)]) }
        container.display(Hosts.current.widgetSurface(view))
    }

    func setPlayable(_ playable: Bool) { container.setPlayable(playable) }
}
