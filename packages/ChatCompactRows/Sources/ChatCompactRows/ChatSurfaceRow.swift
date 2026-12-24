import Foundation
import HostedRows; import InputDataUI
import LoomCore
import LoomUI
import LoomWidgets

public protocol ChatSurfaceRow: HostedRowItem {
    func surface(key: Int) -> Value?
    func surfaceControl(for element: Element, key: Int, in history: LoomView) -> LoomNativeControl?
}

public class ChatSurfaceControl: LoomHostedControl, LoomSceneProjectedControl {
    public static let sourcePrefix = "chatsurface:"
    public let projectedView: LoomView

    init(_ view: LoomView) {
        projectedView = view
        super.init(view)
    }

    static func record(key: Int, view: LoomView, frame: CGRect, extra: [String: Value] = [:]) -> Value {
        let source = "\(sourcePrefix)\(key):\(UInt(bitPattern: ObjectIdentifier(view).hashValue))"
        return .record(LoomRecord(["kind": "surface", "source": .string(source), "x": .double(frame.minX), "y": .double(frame.minY),
                                   "w": .double(frame.width), "h": .double(frame.height)].merging(extra) { _, extra in extra }))
    }
}

final class ChatWidgetSurfaceControl: ChatSurfaceControl, LoomNativePlaybackControl {
    private let container = LoomWidgetHostView()
    private let session: LoomWidgetSession

    init(_ session: LoomWidgetSession, item: ChatCompactLoomWidgetItem, element: Element, key: Int, in history: LoomView) {
        self.session = session
        let view = session.makeView(width: item.contentSize.width)
        super.init(view)
        let interaction = item.chatInteraction
        container.returnToInput = { [weak interaction] in interaction?.focusInputField() }
        container.captureHint = L.plugins.pressEscToExit
        container.released = { [weak history, weak element] in element.map { _ = history?.releaseNative(for: $0) } }
        container.focusMoved = { [weak history] in _ = history?.handle("widgetFocus", [.int(key), .bool($0)]) }
        container.display(Hosts.current.widgetSurface(view))
    }

    func setPlayable(_ playable: Bool) { container.setPlayable(playable) }
}
