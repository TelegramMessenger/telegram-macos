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
        PlatformWindowInfo.make(processIdentifier: window.processIdentifier, isTopLevel: window.isTopLevel, isVisible: window.isVisible,
                                isObscured: window.isCloaked, isMinimized: window.isMinimized, isFloating: isTopmost || window.isToolWindow,
                                boundsEmpty: visibleBounds.isEmpty, ownerName: window.displayName, title: title, frame: layout.frame(of: visibleBounds))
    }
}

public protocol WindowsWindowSource: AnyObject {
    func window(_ handle: UInt) -> WindowsWindowDetails?
}

extension WindowsWindowSource {
    func info(number: Int, in layout: WindowsDisplayLayout) -> PlatformWindowInfo? {
        guard let details = number > 0 ? window(UInt(number)) : nil,
              PlatformWindowInfo.matches(handle: details.window.handle, number: number) else { return nil }
        return details.info(in: layout)
    }
}
