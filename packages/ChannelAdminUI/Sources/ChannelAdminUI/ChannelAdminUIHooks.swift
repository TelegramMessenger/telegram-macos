import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import AudioPlayerCore
import SwiftSignalKit

public extension AppAction where Input == (NavigationViewController, PeerId), Output == Void {
    static var channelAdminPushPeerInfo: Self { .init("channelAdmin.pushPeerInfo") }
}

public extension AppAction where Input == (TelegramChannel, Peer, ChannelParticipant?), Output == [ContextMenuItem] {
    static var channelAdminParticipantModerationMenuItems: Self { .init("channelAdmin.participantModerationMenuItems") }
}

public struct ChannelAdminUIHooks {
    public let messageWithUpdatedTimestamp: (Message, Int32) -> Message
    public let getAudioPlayer: (any AccountContextProtocol) -> APController?
    public let makeInlineAudioPlayerContextObject: (APController, any AccountContextProtocol) -> Any
    public let showInlineAudioPlayer: (APController, any AccountContextProtocol) -> Void
    public var selectAdminCandidate: (any AccountContextProtocol, PeerId, String) -> Signal<(PeerId, ChannelParticipant?)?, NoError> = { _, _, _ in .complete() }
    public var chatMessagePhoto: (Account, ImageMediaReference, NSSize, CGFloat) -> Signal<ImageDataTransformation, NoError> = { _, _, _, _ in .complete() }

    public init(messageWithUpdatedTimestamp: @escaping (Message, Int32) -> Message,
                getAudioPlayer: @escaping (any AccountContextProtocol) -> APController?,
                makeInlineAudioPlayerContextObject: @escaping (APController, any AccountContextProtocol) -> Any,
                showInlineAudioPlayer: @escaping (APController, any AccountContextProtocol) -> Void) {
        self.messageWithUpdatedTimestamp = messageWithUpdatedTimestamp
        self.getAudioPlayer = getAudioPlayer
        self.makeInlineAudioPlayerContextObject = makeInlineAudioPlayerContextObject
        self.showInlineAudioPlayer = showInlineAudioPlayer
    }

    private static var _shared: ChannelAdminUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: ChannelAdminUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("ChannelAdminUIHooks.install must be called before channel admin screens are used")
        return .placeholder
    }

    public static func install(_ hooks: ChannelAdminUIHooks) {
        assert(Thread.isMainThread, "ChannelAdminUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = ChannelAdminUIHooks(messageWithUpdatedTimestamp: { message, _ in
        message
    }, getAudioPlayer: { _ in
        nil
    }, makeInlineAudioPlayerContextObject: { controller, _ in
        controller
    }, showInlineAudioPlayer: { _, _ in
    })
}
