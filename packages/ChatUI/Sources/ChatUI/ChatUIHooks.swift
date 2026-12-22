import Foundation
import LoomTelegramAPI
import LoomUI
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramLinks
import TelegramCallsCore
import TelegramMedia
import ChatHistoryModel
import ChatModeTypes
import InputView
import AppAnalytics
import InputDataUI

public struct ChatUIHooks {
    public var sponsoredHistory: (any AccountContextProtocol, PeerId) -> (messages: Signal<(Int32?, [Message]), NoError>, actions: LoomSponsoredActions) = { _, _ in
        (.never(), LoomSponsoredActions(viewed: { _ in }, opened: { _, _ in }, removed: { _ in }))
    }
    public var inlineResults: (any AccountContextProtocol) -> LoomInlineResults<ChatContextResultCollection> = { _ in .mock([:]) }
    public typealias DraftMessages = (
        load: (MessageId) -> Signal<Message?, NoError>,
        enqueue: (PeerId, EnqueueMessage) -> Signal<[MessageId?], NoError>,
        edit: (MessageId, String, [MessageAttribute], OutgoingScheduleInfoMessageAttribute?) -> Signal<RequestEditMessageResult, RequestEditMessageError>
    )
    public var draftMessages: (any AccountContextProtocol) -> DraftMessages = { _ in ({ _ in .complete() }, { _, _ in .complete() }, { _, _, _, _ in .complete() }) }
    public var clearNotifies: (PeerId, MessageId) -> Void = { _, _ in }
    public var closeEntertainmentPopover: (any AccountContextProtocol) -> Void = { _ in }
    public var updateEntertainment: (any AccountContextProtocol, ChatInteraction) -> Void = { _, _ in }
    public typealias ForwardPicker = (any AccountContextProtocol, [Message], @escaping ([MessageId], Bool) -> Signal<[Message], NoError>, AnalyticsContext, AnalyticsFlows.ChatForwardPicker.EntryPoint?, AnalyticsForwardPickerJourney?) -> Void
    public var presentForwardPicker: ForwardPicker = { _, _, _, _, _, journey in journey?.discard() }
    public var showShare: (any AccountContextProtocol, ShareObject, () -> Void) -> Void = { _, _, _ in }
    public func showForwardPicker(_ context: any AccountContextProtocol, _ messages: [Message], _ getMessages: @escaping ([MessageId], Bool) -> Signal<[Message], NoError>, analyticsContext: AnalyticsContext, entry: AnalyticsFlows.ChatForwardPicker.EntryPoint?, journey: AnalyticsForwardPickerJourney?) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext).restricting(messages: messages)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let lookup: ([MessageId], Bool) -> Signal<[Message], NoError> = { ids, album in
            var lookupOrigin = origin
            for id in ids { lookupOrigin = lookupOrigin.restricting(peerId: id.peerId) }
            let presentation = lookupOrigin.beginPresentation()
            defer { presentation.end() }
            return lookupOrigin.preservingPresentation(getMessages(ids, album) |> mapToSignal { messages in
                let resultOrigin = lookupOrigin.restricting(messages: messages)
                return resultOrigin.preservingPresentation(.single(messages))
            })
        }
        journey?.restrict(to: origin)
        presentForwardPicker(context, messages, lookup, origin, entry, journey)
    }
    public var showReplyForward: (any AccountContextProtocol, Message, EngineMessageReplySubject, @escaping () -> Void) -> Void = { _, _, _, _ in }
    public typealias ChatRoute = (LoomScreenController?, any AccountContextProtocol, ChatLocation, ChatFocusTarget?, ChatInitialAction?, Bool, AnalyticsContext?) -> Void
    public var openChat: ChatRoute = { _, _, _, _, _, _, _ in }
    public func navigateToChat(_ context: any AccountContextProtocol, _ location: ChatLocation) {
        navigateToChatWithFocus(context, location, nil, nil)
    }
    public func navigateToChatWithFocus(_ context: any AccountContextProtocol, _ location: ChatLocation, _ focus: ChatFocusTarget?, _ action: ChatInitialAction?) {
        openChat(nil, context, location, focus, action, false, nil)
    }
    public var pushPeerMedia: (LoomScreenController?, any AccountContextProtocol, PeerId, ThreadInfo?, AnalyticsContext) -> Void = { _, _, _, _, _ in }
    public typealias PeerInfoRoute = (LoomScreenController?, any AccountContextProtocol, PeerId, ThreadInfo?, PeerExpiringStoryListContext?, PeerMediaCollectionMode?, Int32?, AnalyticsContext) -> Void
    public var pushPeerInfo: PeerInfoRoute = { _, _, _, _, _, _, _, _ in }
    public func navigateToChatObserved(_ source: LoomScreenController?, _ context: any AccountContextProtocol, _ location: ChatLocation, _ focus: ChatFocusTarget?, _ action: ChatInitialAction?, _ additional: Bool, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, location.peerId, inherited: analyticsContext) { openChat(source, context, location, focus, action, additional, $0) }
    }
    public func pushPeerInfoObserved(_ source: LoomScreenController?, _ context: any AccountContextProtocol, _ peerId: PeerId, _ thread: ThreadInfo?, _ stories: PeerExpiringStoryListContext?, _ mode: PeerMediaCollectionMode?, _ album: Int32?, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, peerId, inherited: analyticsContext) { pushPeerInfo(source, context, peerId, thread, stories, mode, album, $0) }
    }
    public var showSingleStory: (any AccountContextProtocol, StoryId, StoryInitialIndex?, (() -> Void)?, AnalyticsContext) -> Void = { _, _, _, _, _ in }
    public func showSingleStoryObserved(_ context: any AccountContextProtocol, _ storyId: StoryId, _ initialId: StoryInitialIndex?, _ emptyCallback: (() -> Void)?, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, storyId.peerId, inherited: analyticsContext) { showSingleStory(context, storyId, initialId, emptyCallback, $0) }
    }
    public func showStoriesObserved(_ context: any AccountContextProtocol, _ isHidden: Bool, _ initialId: StoryInitialIndex?, _ singlePeer: Bool, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, initialId?.peerId ?? context.peerId, inherited: analyticsContext) { showStories(context, isHidden, initialId, singlePeer, $0) }
    }
    public var showStories: (any AccountContextProtocol, Bool, StoryInitialIndex?, Bool, AnalyticsContext?) -> Void = { _, _, _, _, _ in }
    public var showInlineAudioPlayer: (APController, any AccountContextProtocol, @escaping (APController) -> Void) -> Void = { _, _, _ in }
    public var restoreInlineAudioPlayer: (LoomNavigationHost, APController, any AccountContextProtocol, @escaping (APController) -> Void) -> Void = { _, _, _, _ in }
    public var showSendAudio: (any AccountContextProtocol, ChatInteraction, (() -> ModalMorphRegion?)?) -> Void = { _, _, _ in }
    public typealias PreviewSender = ([URL], ChatInteraction, Bool, Updated_ChatTextInputState?, AnalyticsContext, AnalyticsMediaJourney?, @escaping () -> Bool, @escaping () -> ModalMorphRegion?) -> Void
    public var showPreviewSender: PreviewSender = { _, _, _, _, _, journey, _, _ in journey?.discard() }
    public var removeChatInteractively: (any AccountContextProtocol, PeerId, Int64?, PeerId?) -> Signal<Bool, NoError> = { _, _, _, _ in .single(false) }
    public var requestOrJoinGroupCall: (any AccountContextProtocol, PeerId?, PeerId, CachedChannelData.ActiveCall?, GroupCallInfo?, String?, InternalGroupCallReference?) -> Signal<ChatGroupCallJoinResult, NoError> = { _, _, _, _, _, _, _ in .single(.fail) }
    public var createVoiceChat: (any AccountContextProtocol, PeerId, Bool) -> Void = { _, _, _ in }
    public var editForumTopic: (PeerId, MessageHistoryThreadData, Int64, any AccountContextProtocol) -> Void = { _, _, _, _ in }
    public var createForumTopic: (PeerId, any AccountContextProtocol) -> Void = { _, _ in }
    public var getGroupCallPanelData: (any AccountContextProtocol, PeerId) -> Signal<GroupCallPanelData?, NoError> = { _, _ in .single(nil) }
    public var addForumMembers: ((any AccountContextProtocol, PeerId) -> Disposable)? = nil
    public var makeForumSidebarRows: ((any AccountContextProtocol, @escaping (Int64?, MessageId?) -> Void) -> any ForumSidebarRowsContent)? = nil
    public var updateForumSidebarPane: ((any AccountContextProtocol, LoomScreenController, LoomScreenController?, Bool) -> Void)? = nil
    public var createGroupDirectly: (any AccountContextProtocol, [PeerId]) -> Void = { _, _ in }
    public var openSpamBot: (any AccountContextProtocol, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Void = { _, _ in }
    public var appIsLocked: () -> Signal<Bool, NoError>? = { return nil }
    public var appIsLockedValue: () -> Bool? = { return nil }

    public init() {}

    private static var _shared: ChatUIHooks?

    public static var shared: ChatUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("ChatUIHooks.install must be called before the chat screen is used")
        return .placeholder
    }

    public static func install(_ hooks: ChatUIHooks) {
        assert(Thread.isMainThread, "ChatUIHooks.install must be called on the main thread")
        installChatCoreHooksIfNeeded()
        installChatHeaderPanelsHooksIfNeeded()
        installChatInputPanelHooksIfNeeded()
        _shared = hooks
    }

    public static let placeholder = ChatUIHooks()
}
