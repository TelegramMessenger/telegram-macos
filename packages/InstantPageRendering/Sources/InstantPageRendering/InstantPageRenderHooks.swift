import Cocoa

public struct InstantPageRenderHooks {
    public let renderMath: (String, CGFloat, NSColor, InstantPageMathMode, Bool) -> InstantPageMathRenderResult?

    public init(renderMath: @escaping (String, CGFloat, NSColor, InstantPageMathMode, Bool) -> InstantPageMathRenderResult?) {
        self.renderMath = renderMath
    }

    private static var value: InstantPageRenderHooks?
    public static var shared: InstantPageRenderHooks {
        guard let value = value else {
            preconditionFailure("InstantPageRenderHooks not installed")
        }
        return value
    }
    public static func install(_ hooks: InstantPageRenderHooks) {
        InstantPageFormulaMedia.register()
        self.value = hooks
    }
}
