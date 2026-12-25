import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InputView
import LoomUI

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

public struct PollResultsHooks {
    public var agentRewrite: ((Int64, PeerId, String) -> Signal<String, NoError>?)?
    public var agentGlow: ((LoomView, CGRect, CGFloat) -> () -> Void)?

    public init() {}

    public private(set) static var shared = PollResultsHooks()

    public static func install(_ hooks: PollResultsHooks) {
        assert(Thread.isMainThread, "PollResultsHooks.install must be called on the main thread")
        shared = hooks
    }
}
