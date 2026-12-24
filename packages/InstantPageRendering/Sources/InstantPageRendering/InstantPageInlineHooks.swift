#if canImport(QuartzCore)
import LoomUI; import Foundation
import TelegramCore

public protocol InstantPageInlineSurface: AnyObject {
    var view: LoomView { get }
    func update(page: InstantPage, theme: InstantPageTheme, width: CGFloat) -> CGFloat?
}

public struct InstantPageInlineHooks {
    public let makeSurface: (AnyObject?) -> (any InstantPageInlineSurface)?

    public init(makeSurface: @escaping (AnyObject?) -> (any InstantPageInlineSurface)?) {
        self.makeSurface = makeSurface
    }

    public private(set) static var shared = InstantPageInlineHooks(makeSurface: { _ in nil })

    public static func install(_ hooks: InstantPageInlineHooks) {
        shared = hooks
    }
}
#endif
