import Colors; import Foundation

public struct InstantPageRenderHooks {
    public let renderMath: (String, CGFloat, PlatformColor, InstantPageMathMode, Bool) -> InstantPageMathRenderResult?

    public init(renderMath: @escaping (String, CGFloat, PlatformColor, InstantPageMathMode, Bool) -> InstantPageMathRenderResult?) {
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
        #if os(macOS) && !LOOM_PORTABLE
        InstantPageFormulaMedia.register()
        #endif
        self.value = hooks
    }
}
