import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramCallsCore
import LottiePlayer
import TelegramContext
import TelegramTheme
import InputDataUI
import InputView
import LoomUI
import TelegramUtils
import TgVoipWebrtc

public extension AppAction where Input == (LoomNavigationHost, PeerId), Output == Void {
    static var groupCallPushPeerInfo: Self { .init("groupCall.pushPeerInfo") }
}

public extension AppAction where Input == Void, Output == Bool {
    static var groupCallIsExternalChatOpen: Self { .init("groupCall.isExternalChatOpen") }
}

public extension AppAction where Input == (PeerId, (StickerPackItem, NSRect?) -> Void, (() -> Void)?, TelegramPresentationTheme, String, Window?, StickerFrameSource), Output == Void {
    static var groupCallShowReactionsWindow: Self { .init("groupCall.showReactionsWindow") }
}

public extension AppAction where Input == (String, [MessageTextEntity], Int), Output == Any? {
    static var groupCallMessageLink: Self { .init("groupCall.messageLink") }
}


public protocol GroupCallRichInput: AnyObject {
    var responder: NSResponder? { get }
    func applyTransform(_ reason: InputViewTransformReason)
    func insertRichText(_ text: Updated_ChatTextInputState)
}

public protocol GroupCallDesktopCapturerPicker: AnyObject {
    var mode: VideoSourceMacMode { get }
    var windowLevel: NSWindow.Level { get set }
    func orderFrontPicker()
    func orderOutPicker()
    func updateDefaultMuted(_ muted: Bool)
}

public typealias CallRoomBinding = (
    key: String, close: () -> Void, invited: ([PeerId]) -> Signal<[PeerId: Peer], NoError>, peer: (PeerId) -> Signal<PeerView, NoError>
)

public struct GroupCallScreenUIHooks {
    public var callRoom: ((any AccountContextProtocol, GroupCallLoomSession) -> CallRoomBinding?)?
    public var settingsSession: ((any AccountContextProtocol, GroupCallSettingsInput) -> (key: String, close: () -> Void)?)?
    public let forceUpdateStatusBarIconByDockTile: (any SharedAccountContextProtocol) -> Void
    public let getCrossAccountGroupCall: (any SharedAccountContextProtocol) -> GroupCallContext?
    public let updateCurrentGroupCallValue: (any SharedAccountContextProtocol, GroupCallContext?) -> Void
    public let showGroupCall: (any SharedAccountContextProtocol, GroupCallContext) -> Void
    public let makeVolumeMenuItem: (CGFloat, ((CGFloat, Bool) -> Void)?) -> ContextMenuItem
    public let groupCallContext: (any SharedAccountContextProtocol) -> Signal<GroupCallContext?, NoError>
    public let makeMessageEmojiPicker: (any AccountContextProtocol, @escaping (String) -> Void, @escaping (TelegramMediaFile) -> Void) -> LoomScreenController?
    public var emojiesReactions: (any AccountContextProtocol, Int) -> Signal<ItemCollectionsView, NoError> = { _, _ in .complete() }
    public var makeCustomReactionEffect: (any AccountContextProtocol, Int64, CGSize) -> LoomOverlayEffect? = { _, _, _ in nil }
    public var makeNewVoiceChatConfirmation: (any AccountContextProtocol, PeerId?) -> Signal<Bool, NoError> = { _, _ in .complete() }
    public var selectGroupCallJoiner: (any AccountContextProtocol, PeerId, @escaping (PeerId, Date?, Bool) -> Void, Bool) -> Void = { _, _, _, _ in }
    public var isCallActionBlockedByPasscodeLock: (Window) -> Bool = { _ in true }
    public var presentDesktopCapturerWindow: (VideoSourceMacMode, @escaping (VideoSourceMac, Bool) -> Void, DevicesContext, Bool, (any AccountContextProtocol)?) -> (any GroupCallDesktopCapturerPicker)? = { _, _, _, _, _ in nil }
    public var findRichInput: (NSView, String) -> (any GroupCallRichInput)? = { _, _ in nil }

    public init(forceUpdateStatusBarIconByDockTile: @escaping (any SharedAccountContextProtocol) -> Void,
                getCrossAccountGroupCall: @escaping (any SharedAccountContextProtocol) -> GroupCallContext?,
                updateCurrentGroupCallValue: @escaping (any SharedAccountContextProtocol, GroupCallContext?) -> Void,
                showGroupCall: @escaping (any SharedAccountContextProtocol, GroupCallContext) -> Void,
                makeVolumeMenuItem: @escaping (CGFloat, ((CGFloat, Bool) -> Void)?) -> ContextMenuItem,
                groupCallContext: @escaping (any SharedAccountContextProtocol) -> Signal<GroupCallContext?, NoError>,
                makeMessageEmojiPicker: @escaping (any AccountContextProtocol, @escaping (String) -> Void, @escaping (TelegramMediaFile) -> Void) -> LoomScreenController? = { _, _, _ in nil }) {
        self.forceUpdateStatusBarIconByDockTile = forceUpdateStatusBarIconByDockTile
        self.getCrossAccountGroupCall = getCrossAccountGroupCall
        self.updateCurrentGroupCallValue = updateCurrentGroupCallValue
        self.showGroupCall = showGroupCall
        self.makeVolumeMenuItem = makeVolumeMenuItem
        self.groupCallContext = groupCallContext
        self.makeMessageEmojiPicker = makeMessageEmojiPicker
    }

    private static var _shared: GroupCallScreenUIHooks?

    public static var shared: GroupCallScreenUIHooks {
        if let value = _shared {
            return value
        }
        preconditionFailure("GroupCallScreenUIHooks.install must be called before group call screens are used")
    }

    public static func install(_ hooks: GroupCallScreenUIHooks) {
        assert(Thread.isMainThread, "GroupCallScreenUIHooks.install must be called on the main thread")
        _shared = hooks
    }
}
