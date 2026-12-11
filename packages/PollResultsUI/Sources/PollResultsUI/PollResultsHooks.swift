import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramMediaImages
import MediaSenderTypes
import InputView
import LoomCore

public struct NewPollSchedule {
    public var date: Date
    public var repeatPeriod: Int32?

    public init(date: Date, repeatPeriod: Int32?) {
        self.date = date
        self.repeatPeriod = repeatPeriod
    }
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

public extension AppAction where Input == (PeerId, any NewPollChatInteraction, (TelegramMediaFile) -> Void), Output == ViewController? {
    static var pollResultsMakeStickersPicker: Self { .init("pollResults.makeStickersPicker") }
}

public protocol PollStatsChartBuilder: AnyObject {
    func setSkeleton(_ id: String, seriesCount: Int) -> Value
    func updateLines(_ id: String, graph: StatsGraph?, seriesCount: Int) -> Value
}

public struct PollResultsHooks {
    public let generateMedia: (MediaSenderContainer, Account, Bool) -> Signal<(Media, String), NoError>
    public var agentRewrite: ((PeerId, String) -> Signal<String, NoError>?)? = nil
    public var agentGlow: ((CALayer, NSRect, CGFloat) -> () -> Void)? = nil
    public var makeLocationPickerModal: ((any NewPollChatInteraction, @escaping (TelegramMediaMap) -> Void) -> ModalViewController?)? = nil
    public var makeStatsChartBuilder: (() -> any PollStatsChartBuilder)? = nil
    public var makeEmojiPicker: ((any AccountContextProtocol, @escaping (TelegramMediaFile) -> Void, @escaping (String) -> Void) -> ViewController?)? = nil

    public init(generateMedia: @escaping (MediaSenderContainer, Account, Bool) -> Signal<(Media, String), NoError>) {
        self.generateMedia = generateMedia
    }

    private static var _shared: PollResultsHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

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
