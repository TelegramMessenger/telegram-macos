import AppKit
import PlatformServices
import Strings

public extension LoomPlatformView {
    static var focusedEventRoute: (any LoomPageView) -> (LoomInputEvent) -> Bool = { $0.routeCapturedPointer }
}

public extension PlatformResponder {
    func keyDown(with event: PlatformInputEvent) { (event as? NSEvent).map { keyDown(with: $0) } }
    func rightMouseDown(with event: PlatformInputEvent) { (event as? NSEvent).map { rightMouseDown(with: $0) } }
}

public final class HoverTooltip: NSObject {
    public private(set) weak var host: (any LoomPageView)?
    public let text: () -> String
    private var tags: [Int] = []

    public init(_ tips: [CGRect], in host: any LoomPageView, text: @escaping () -> String) {
        (self.host, self.text) = (host, text)
        super.init()
        tags = tips.map { host.addToolTip($0, owner: self, userData: nil) }
    }

    deinit { if let host { tags.forEach(host.removeToolTip) } }

    @objc(view:stringForToolTip:point:userData:) private func text(_ view: AnyObject, tag: Int, point: CGPoint, data: OpaquePointer?) -> String {
        view === host && tags.contains(tag) ? text() : ""
    }
}
