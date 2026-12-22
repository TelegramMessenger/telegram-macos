import Cocoa

public struct LockdownDialogsHooks {
    public var startRadialDust: (NSView, NSView, NSView, CGPoint, NSView, @escaping () -> Void, @escaping () -> Void) -> (() -> Void)
    public var renderLockFrames: (Int) -> [CGImage?]

    public init(
        startRadialDust: @escaping (NSView, NSView, NSView, CGPoint, NSView, @escaping () -> Void, @escaping () -> Void) -> (() -> Void) = { _, _, _, _, _, _, done in
            done()
            return {}
        },
        renderLockFrames: @escaping (Int) -> [CGImage?] = { _ in [] }
    ) {
        self.startRadialDust = startRadialDust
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
