import Foundation
import QuartzCore
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatModeTypes
import InputView
import LoomCore
import InputDataUI

public struct NewPollSchedule {
    public var date: Date
    public var repeatPeriod: Int32?
}

public protocol NewPollChatInteraction: AnyObject {
    var pollContext: (any AccountContextProtocol) { get }
    var pollPeerId: PeerId { get }
    var pollMainPeer: Peer? { get }
    func sendPollMedias(_ medias: [Media], _ caption: ChatTextInputState, _ isCollage: Bool, _ additionText: ChatTextInputState?, _ silent: Bool, _ atDate: NewPollSchedule?, _ isSpoiler: Bool, _ messageEffect: AvailableMessageEffects.MessageEffect?, _ leadingText: Bool)
    func appendPollOption(_ messageId: MessageId, _ option: TelegramMediaPollOption)
}

public extension AppAction where Input == PeerId, Output == Void {
    static var pollResultsOpenPeerInfo: Self { .init("pollResults.openPeerInfo") }
}

public extension AppAction where Input == (PeerId, any NewPollChatInteraction, (TelegramMediaFile) -> Void), Output == LoomScreenHost? {
    static var pollResultsMakeStickersPicker: Self { .init("pollResults.makeStickersPicker") }
}

public struct PollComposerInput {
    public let peerId: PeerId
    public let preset: Value
    public let attachments: Signal<Value, NoError>
    public let prepared: (String) -> Media?
    public let start: (String, Disposable) -> Void
    public let progress: (String, Float) -> Void
    public let uploaded: (String, Media?) -> Void
    public let remove: (String) -> Void
    public let rewrite: (Value, @escaping (Value) -> Void) -> Void
    public let cancelRewrite: () -> Void
    public let send: (Value) -> Void
    public let addOption: (Value) -> Void
}

public struct PollResultsHooks {
    public var pollComposer: ((any AccountContextProtocol, PollComposerInput) -> (key: String, close: () -> Void)?)?
    public let generateMedia: (MediaSenderContainer, Account, Bool) -> Signal<(Media, String), NoError>
    public var agentRewrite: ((Int64, PeerId, String) -> Signal<String, NoError>?)? = nil
    public var agentGlow: ((CALayer, NSRect, CGFloat) -> () -> Void)? = nil
    public var makeEmojiPicker: ((any AccountContextProtocol, @escaping (TelegramMediaFile) -> Void, @escaping (String) -> Void) -> LoomScreenHost?)? = nil

    public init(generateMedia: @escaping (MediaSenderContainer, Account, Bool) -> Signal<(Media, String), NoError>) {
        self.generateMedia = generateMedia
    }

    private static var _shared: PollResultsHooks?

    public static var shared: PollResultsHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("PollResultsHooks.install must be called before the poll results screens are used")
        return .placeholder
    }

    public static func install(_ hooks: PollResultsHooks) {
        assert(Thread.isMainThread, "PollResultsHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = PollResultsHooks(
        generateMedia: { _, _, _ in .complete() }
    )
}
