import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import InputDataUI
import ChatModeTypes
import TelegramUtils

public extension AppAction where Input == (NavigationViewController, PeerId), Output == Void {
    static var groupCallPushPeerInfo: Self { .init("groupCall.pushPeerInfo") }
}

public extension AppAction where Input == Void, Output == Bool {
    static var groupCallIsExternalChatOpen: Self { .init("groupCall.isExternalChatOpen") }
}

public extension AppAction where Input == (PeerId, (StickerPackItem, NSRect?) -> Void, (() -> Void)?, TelegramPresentationTheme, String, Window?, NSView & StickerFramesCollector), Output == Void {
    static var groupCallShowReactionsWindow: Self { .init("groupCall.showReactionsWindow") }
}

public extension AppAction where Input == (NSRect, [ContextReaction], (MessageReaction.Reaction, Bool, NSRect?) -> Void, ((NSView & StickerFramesCollector) -> Void)?, TelegramPresentationTheme, Window?), Output == NSView {
    static var groupCallMakeReactionsListView: Self { .init("groupCall.makeReactionsListView") }
}

public extension AppAction where Input == (String, [MessageTextEntity]), Output == NSAttributedString {
    static var groupCallFormatMessageText: Self { .init("groupCall.formatMessageText") }
}

public extension AppAction where Input == Void, Output == AccountGroupCallContextCacheImpl {
    static var groupCallCachedGroupCallContexts: Self { .init("groupCall.cachedGroupCallContexts") }
}

public struct GroupCallScreenUIHooks {
    public let forceUpdateStatusBarIconByDockTile: (any SharedAccountContextProtocol) -> Void
    public let getCrossAccountGroupCall: (any SharedAccountContextProtocol) -> GroupCallContext?
    public let updateCurrentGroupCallValue: (any SharedAccountContextProtocol, GroupCallContext?) -> Void
    public let showGroupCall: (any SharedAccountContextProtocol, GroupCallContext) -> Void
    public let makeVolumeMenuItem: (CGFloat, ((CGFloat, Bool) -> Void)?) -> ContextMenuItem
    public let generateFakeIconReversed: (NSColor, NSColor) -> CGImage
    public let generateScamIconReversed: (NSColor, NSColor) -> CGImage
    public let reactionsListWidth: (Int, Int, Bool) -> CGFloat
    public let groupCallContext: (any SharedAccountContextProtocol) -> Signal<GroupCallContext?, NoError>
    public let makeMessageEmojiPicker: (any AccountContextProtocol, @escaping (String) -> Void, @escaping (TelegramMediaFile) -> Void) -> LoomScreenController?
    public var emojiesReactions: (any AccountContextProtocol, Int) -> Signal<ItemCollectionsView, NoError> = { _, _ in .complete() }
    public var availableReactionsState: (any AccountContextProtocol) -> Signal<AvailableReactions?, NoError> = { _ in .single(nil) }
    public var playCustomReactionEffect: (NSView, NSRect, any AccountContextProtocol, Int64) -> Void = { _, _, _, _ in }
    public var hasPremiumStatusControl: (Peer, Bool) -> Bool = { _, _ in false }
    public var premiumStatusControlSize: (Peer, Bool, Bool) -> NSSize? = { _, _, _ in nil }
    public var requestMicrophonePermission: () -> Signal<Bool, NoError> = { .single(true) }
    public var openMicrophoneSystemSettings: () -> Void = {}

    public init(forceUpdateStatusBarIconByDockTile: @escaping (any SharedAccountContextProtocol) -> Void,
                getCrossAccountGroupCall: @escaping (any SharedAccountContextProtocol) -> GroupCallContext?,
                updateCurrentGroupCallValue: @escaping (any SharedAccountContextProtocol, GroupCallContext?) -> Void,
                showGroupCall: @escaping (any SharedAccountContextProtocol, GroupCallContext) -> Void,
                makeVolumeMenuItem: @escaping (CGFloat, ((CGFloat, Bool) -> Void)?) -> ContextMenuItem,
                generateFakeIconReversed: @escaping (NSColor, NSColor) -> CGImage,
                generateScamIconReversed: @escaping (NSColor, NSColor) -> CGImage,
                reactionsListWidth: @escaping (Int, Int, Bool) -> CGFloat,
                groupCallContext: @escaping (any SharedAccountContextProtocol) -> Signal<GroupCallContext?, NoError>,
                makeMessageEmojiPicker: @escaping (any AccountContextProtocol, @escaping (String) -> Void, @escaping (TelegramMediaFile) -> Void) -> LoomScreenController? = { _, _, _ in nil }) {
        self.forceUpdateStatusBarIconByDockTile = forceUpdateStatusBarIconByDockTile
        self.getCrossAccountGroupCall = getCrossAccountGroupCall
        self.updateCurrentGroupCallValue = updateCurrentGroupCallValue
        self.showGroupCall = showGroupCall
        self.makeVolumeMenuItem = makeVolumeMenuItem
        self.generateFakeIconReversed = generateFakeIconReversed
        self.generateScamIconReversed = generateScamIconReversed
        self.reactionsListWidth = reactionsListWidth
        self.groupCallContext = groupCallContext
        self.makeMessageEmojiPicker = makeMessageEmojiPicker
    }

    private static var _shared: GroupCallScreenUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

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
