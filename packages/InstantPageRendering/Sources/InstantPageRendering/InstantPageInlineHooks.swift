import LoomUI; import Foundation
import TelegramCore

public protocol InstantPageInlineSurface: AnyObject {
    var view: any LoomPageView { get }
    var height: CGFloat { get }
    var canCopy: Bool { get set }
    var openUrl: ((InstantPageUrlItem) -> Void)? { get set }
    func update(page: InstantPage, theme: InstantPageTheme, width: CGFloat) -> CGFloat?
}

public enum InstantPageInlineHooks {
    public static var makeSurface: (AnyObject?) -> (any InstantPageInlineSurface)? = { _ in nil }
}
