import Foundation
import PlatformServices

public struct WindowsWindowDetails: Equatable {
    public let window: WindowsWindowRecord
    public let title: String?
    public let visibleBounds: WindowsRect
    public let isTopmost: Bool

    public init(window: WindowsWindowRecord, title: String?, visibleBounds: WindowsRect, isTopmost: Bool = false) {
        (self.window, self.title, self.visibleBounds, self.isTopmost) = (window, title, visibleBounds, isTopmost)
    }

    func info(in layout: WindowsDisplayLayout) -> PlatformWindowInfo? {
        guard window.processIdentifier > 0, window.isTopLevel, window.isVisible, !window.isCloaked, !window.isMinimized,
              !visibleBounds.isEmpty, let frame = layout.frame(of: visibleBounds) else { return nil }
        return PlatformWindowInfo(processIdentifier: window.processIdentifier, layer: isTopmost || window.isToolWindow ? 3 : 0,
                                  ownerName: Self.text(window.displayName), title: Self.text(title), frame: frame)
    }

    private static func text(_ value: String?) -> String? {
        value.flatMap { $0.isEmpty ? nil : $0 }
    }
}

public protocol WindowsWindowSource: AnyObject {
    func window(_ handle: UInt) -> WindowsWindowDetails?
}

extension WindowsWindowSource {
    func info(number: Int, in layout: WindowsDisplayLayout) -> PlatformWindowInfo? {
        guard number > 0, let details = window(UInt(number)), details.window.handle == UInt(number) else { return nil }
        return details.info(in: layout)
    }
}
