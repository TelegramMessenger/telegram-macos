import Cocoa

public struct LockdownDialogsHooks {
    public var startRadialDust: (NSView, NSView, NSView, CGPoint, NSView, @escaping () -> Void, @escaping () -> Void) -> (() -> Void)
    public var makeLottieWarningView: (Data, NSSize, Bool) -> NSView?
    public var renderLockFrames: (Int) -> [CGImage?]

    public init(
        startRadialDust: @escaping (NSView, NSView, NSView, CGPoint, NSView, @escaping () -> Void, @escaping () -> Void) -> (() -> Void) = { _, _, _, _, _, _, done in
            done()
            return {}
        },
        makeLottieWarningView: @escaping (Data, NSSize, Bool) -> NSView? = { _, _, _ in nil },
        renderLockFrames: @escaping (Int) -> [CGImage?] = { _ in [] }
    ) {
        self.startRadialDust = startRadialDust
        self.makeLottieWarningView = makeLottieWarningView
        self.renderLockFrames = renderLockFrames
    }

    private static var installed: LockdownDialogsHooks?

    public static var shared: LockdownDialogsHooks {
        installed ?? LockdownDialogsHooks()
    }

    public static func install(_ hooks: LockdownDialogsHooks) {
        installed = hooks
    }
}
