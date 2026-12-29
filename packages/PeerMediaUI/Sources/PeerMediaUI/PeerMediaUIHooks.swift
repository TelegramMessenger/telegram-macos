import FeatureNavigation
import AppAnalytics
import ChatCore
import Foundation
import PlatformServices
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import ChatModeTypes
import ChatHistoryModel
import LoomCore
import InputDataUI

public protocol PeerMediaChatRowsHost: AnyObject {
    var referencePresentation: TelegramPresentationTheme? { get set }
    var configuration: LoomScreenConfiguration? { get }
    func attach(window: PlatformWindow, vote: @escaping (EngineMessage.Id, [Data], Bool) -> Void, closePoll: @escaping (EngineMessage.Id) -> Void, revealMedia: @escaping (EngineMessage.Id) -> Void)
    func detach(window: PlatformWindow?)
    func updateMainPeer(_ peer: EnginePeer?)
    func update(_ entries: [ChatHistoryEntry]) -> [Value]
    func givePollVoteFeedback(_ poll: TelegramMediaPoll, for id: EngineMessage.Id)
    func clean()
}

private final class PlaceholderPeerMediaChatRowsHost: PeerMediaChatRowsHost {
    var referencePresentation: TelegramPresentationTheme?
    var configuration: LoomScreenConfiguration? { nil }

    func attach(window: PlatformWindow, vote: @escaping (EngineMessage.Id, [Data], Bool) -> Void, closePoll: @escaping (EngineMessage.Id) -> Void, revealMedia: @escaping (EngineMessage.Id) -> Void) {}
    func detach(window: PlatformWindow?) {}
    func updateMainPeer(_ peer: EnginePeer?) {}
    func update(_ entries: [ChatHistoryEntry]) -> [Value] { [] }
    func givePollVoteFeedback(_ poll: TelegramMediaPoll, for id: EngineMessage.Id) {}
    func clean() {}
}

public enum PeerMediaUIHooks {
    public static var makeChatRowsHost: (any AccountContextProtocol, ChatLocation, ChatMode, Bool, AnalyticsContext) -> any PeerMediaChatRowsHost = { _, _, _, _, _ in PlaceholderPeerMediaChatRowsHost() }
}

final class PeerMediaTab: LoomBoundLibrary {
    private var configuration: LoomScreenConfiguration?

    static func profileColors(_ arguments: LoomScreenArguments) -> Signal<ProfileColors?, NoError> {
        arguments.native("colors") ?? .single(nil)
    }

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let origin: AnalyticsContext = arguments.native("analytics") else { return nil }
        let theme = Self.profileColors(arguments), embedded = arguments.native("embedded") ?? false
        if arguments.id == "peermedia.polls" {
            configuration = pollsTab(context, peerId, embedded, theme, origin)
        } else if arguments.id == "peermedia.savedmessages" {
            let history = SavedMessagesHistory(context: context, peerId: peerId, isEmbeddedInProfile: embedded, profileTheme: theme, analyticsContext: origin)
            configuration = history.driver.configuration(search: history.search)
        } else if let interaction: ChatInteraction = arguments.native("interaction"), let tags: EngineMessage.Tags = arguments.native("tags") {
            if arguments.id == "peermedia.photos" {
                configuration = PeerMediaPhotosHistory(context, peerId, arguments.native("thread"), tags, interaction, embedded, theme, origin).configuration()
            } else {
                configuration = PeerMediaListSource(context, peerId, arguments.native("thread"), tags, interaction, embedded, theme, origin).configuration()
            }
        }
        if configuration == nil { return nil }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        if let configuration { screen.adopt(configuration) }
        configuration = nil
    }
}
