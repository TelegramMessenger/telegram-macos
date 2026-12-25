import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatModeTypes
import InputView
import LoomCore
import LoomUI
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
    public var generateMedia: (MediaSenderContainer, Account, Bool) -> Signal<(Media, String), NoError> = { _, _, _ in .complete() }
    public var agentRewrite: ((Int64, PeerId, String) -> Signal<String, NoError>?)? = nil
    public var agentGlow: ((LoomView, CGRect, CGFloat) -> () -> Void)? = nil

    public init() {}

    public private(set) static var shared = PollResultsHooks()

    public static func install(_ hooks: PollResultsHooks) {
        assert(Thread.isMainThread, "PollResultsHooks.install must be called on the main thread")
        shared = hooks
    }
}
