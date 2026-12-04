import Cocoa
import LoomUI
import Postbox
import TelegramCore

public protocol AlertsPeerAvatarSource: LoomImageSource {
    func replacePeers(_ peers: [Peer])
    func imageName(for peerId: PeerId) -> String
}

public struct AlertsUIHooks {
    public var makePeerAvatarSource: (Account) -> (any AlertsPeerAvatarSource)?
    public var startRadialDust: (NSView, NSView, NSView, CGPoint, NSView, @escaping () -> Void, @escaping () -> Void) -> (() -> Void)
    public var makeLottieWarningView: (Data, NSSize, Bool) -> NSView?
    public var renderLockFrames: (Int) -> [CGImage?]
    public var makeHostedRowSize: (AnyObject, CGFloat, CGFloat) -> Void
    public var hostedRowHeight: (AnyObject) -> CGFloat
    public var hostedRowViewClass: (AnyObject) -> AnyClass?
    public var makeHostedRowView: (AnyObject, NSRect) -> NSView?
    public var updateHostedRowView: (NSView, AnyObject, NSSize, Bool) -> Void
    public var layoutHostedRowView: (NSView, NSRect) -> Void
    public var hostedRowFirstResponder: (NSView) -> NSResponder?

    public init(
        makePeerAvatarSource: @escaping (Account) -> (any AlertsPeerAvatarSource)? = { _ in nil },
        startRadialDust: @escaping (NSView, NSView, NSView, CGPoint, NSView, @escaping () -> Void, @escaping () -> Void) -> (() -> Void) = { _, _, _, _, _, _, done in
            done()
            return {}
        },
        makeLottieWarningView: @escaping (Data, NSSize, Bool) -> NSView? = { _, _, _ in nil },
        renderLockFrames: @escaping (Int) -> [CGImage?] = { _ in [] },
        makeHostedRowSize: @escaping (AnyObject, CGFloat, CGFloat) -> Void = { _, _, _ in },
        hostedRowHeight: @escaping (AnyObject) -> CGFloat = { _ in 0 },
        hostedRowViewClass: @escaping (AnyObject) -> AnyClass? = { _ in nil },
        makeHostedRowView: @escaping (AnyObject, NSRect) -> NSView? = { _, _ in nil },
        updateHostedRowView: @escaping (NSView, AnyObject, NSSize, Bool) -> Void = { _, _, _, _ in },
        layoutHostedRowView: @escaping (NSView, NSRect) -> Void = { _, _ in },
        hostedRowFirstResponder: @escaping (NSView) -> NSResponder? = { _ in nil }
    ) {
        self.makePeerAvatarSource = makePeerAvatarSource
        self.startRadialDust = startRadialDust
        self.makeLottieWarningView = makeLottieWarningView
        self.renderLockFrames = renderLockFrames
        self.makeHostedRowSize = makeHostedRowSize
        self.hostedRowHeight = hostedRowHeight
        self.hostedRowViewClass = hostedRowViewClass
        self.makeHostedRowView = makeHostedRowView
        self.updateHostedRowView = updateHostedRowView
        self.layoutHostedRowView = layoutHostedRowView
        self.hostedRowFirstResponder = hostedRowFirstResponder
    }

    private static var installed: AlertsUIHooks?

    public static var shared: AlertsUIHooks {
        installed ?? AlertsUIHooks()
    }

    public static func install(_ hooks: AlertsUIHooks) {
        installed = hooks
    }
}
