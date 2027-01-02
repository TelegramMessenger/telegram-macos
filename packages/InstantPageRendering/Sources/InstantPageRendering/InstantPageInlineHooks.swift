import LoomUI; import Foundation
import TelegramCore

public protocol InstantPageInlineSurface: AnyObject {
    var view: any LoomPageView { get }
    var height: CGFloat { get }
    var canCopy: Bool { get set }
    var destination: ((String) -> String?)? { get set }
    var openUrl: ((InstantPageUrlItem, Bool) -> Void)? { get set }
    var buttonTapped: ((InstantPageButton) -> Void)? { get set }
    var unsupportedTapped: (() -> Void)? { get set }
    var pressPassed: (() -> Void)? { get set }
    var host: ((LoomMediaSlot) -> (any LoomNativeControl)?)? { get set }
    func media(_ name: Substring) -> [InstantPageMedia]
    func update(page: InstantPage, theme: InstantPageTheme, width: CGFloat, limit: CGFloat?) -> (height: CGFloat, bottom: CGFloat, cut: CGFloat?)?
}

public enum InstantPageInlineHooks {
    public static var makeSurface: (AnyObject?) -> (any InstantPageInlineSurface)? = { _ in nil }
}
