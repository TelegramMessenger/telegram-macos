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

public enum ChatUIHooks {
    public static var sponsoredHistory: (any AccountContextProtocol, PeerId) -> (messages: Signal<(Int32?, [Message]), NoError>, actions: LoomSponsoredActions) = { _, _ in
        (.never(), LoomSponsoredActions(viewed: { _ in }, opened: { _, _ in }, removed: { _ in }))
    }
    public static func showForwardPicker(_ context: any AccountContextProtocol, _ messages: [Message], _ getMessages: @escaping ([MessageId], Bool) -> Signal<[Message], NoError>, analyticsContext: AnalyticsContext, entry: AnalyticsFlows.ChatForwardPicker.EntryPoint?, journey: AnalyticsForwardPickerJourney?) {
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
        let tracking = journey ?? entry.map { AnalyticsForwardPickerJourney(context: origin, entry: $0) }
        guard let modal = LoomScreens.modal("share.modal", context: context, native: ["request": ShareRequest.forward(messages, lookup: lookup), "analyticsContext": origin, "forwardJourney": tracking as Any]) else {
            tracking?.discard()
            return
        }
        var resolved = origin
        if !origin.isExcluded, let child = modal.analyticsContext {
            let captured = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: child)
            if captured.isExcluded || captured.scope == nil { resolved = captured }
        }
        modal.analyticsContext = resolved
        LoomScreens.present(modal, for: context.window)
    }
    public typealias PeerInfoRoute = (LoomScreenController?, any AccountContextProtocol, PeerId, ThreadInfo?, PeerExpiringStoryListContext?, PeerMediaCollectionMode?, Int32?, AnalyticsContext) -> Void
    public static var pushPeerInfo: PeerInfoRoute = { _, _, _, _, _, _, _, _ in }
    public static func pushPeerInfoObserved(_ source: LoomScreenController?, _ context: any AccountContextProtocol, _ peerId: PeerId, _ thread: ThreadInfo?, _ stories: PeerExpiringStoryListContext?, _ mode: PeerMediaCollectionMode?, _ album: Int32?, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, peerId, inherited: analyticsContext) { pushPeerInfo(source, context, peerId, thread, stories, mode, album, $0) }
    }
    public static var showSingleStory: (any AccountContextProtocol, StoryId, StoryInitialIndex?, (() -> Void)?, AnalyticsContext) -> Void = { _, _, _, _, _ in }
    public static func showSingleStoryObserved(_ context: any AccountContextProtocol, _ storyId: StoryId, _ initialId: StoryInitialIndex?, _ emptyCallback: (() -> Void)?, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, storyId.peerId, inherited: analyticsContext) { showSingleStory(context, storyId, initialId, emptyCallback, $0) }
    }
    public static func showStoriesObserved(_ context: any AccountContextProtocol, _ isHidden: Bool, _ initialId: StoryInitialIndex?, _ singlePeer: Bool, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, initialId?.peerId ?? context.peerId, inherited: analyticsContext) { context.showStories(initialId, isHidden: isHidden, singlePeer: singlePeer, analyticsContext: $0) }
    }
    public static var restoreInlineAudioPlayer: (LoomNavigationHost, APController, any AccountContextProtocol, @escaping (APController) -> Void) -> Void = { _, _, _, _ in }
    public typealias PreviewSender = ([URL], ChatInteraction, Bool, Updated_ChatTextInputState?, AnalyticsContext, AnalyticsMediaJourney?, @escaping () -> Bool, @escaping () -> ModalMorphRegion?) -> Void
    public static var showPreviewSender: PreviewSender = { _, _, _, _, _, journey, _, _ in journey?.discard() }
    public static var requestOrJoinGroupCall: (any AccountContextProtocol, PeerId?, PeerId, CachedChannelData.ActiveCall?, GroupCallInfo?, String?, InternalGroupCallReference?) -> Signal<Void, NoError> = { _, _, _, _, _, _, _ in .complete() }
    public static var createVoiceChat: (any AccountContextProtocol, PeerId, Bool) -> Void = { _, _, _ in }
    public static var editForumTopic: (PeerId, MessageHistoryThreadData, Int64, any AccountContextProtocol) -> Void = { _, _, _, _ in }
    public static var createForumTopic: (PeerId, any AccountContextProtocol) -> Void = { _, _ in }
    public static var getGroupCallPanelData: (any AccountContextProtocol, PeerId) -> Signal<GroupCallPanelData?, NoError> = { _, _ in .single(nil) }
    public static var addForumMembers: ((any AccountContextProtocol, PeerId) -> Disposable)? = nil
    public static var makeForumSidebarRows: ((any AccountContextProtocol, @escaping (Int64?, MessageId?) -> Void) -> any ForumSidebarRowsContent)? = nil
    public static var createGroupDirectly: (any AccountContextProtocol, [PeerId]) -> Void = { _, _ in }

    public static func install() {
        installChatCoreHooksIfNeeded()
        installChatHeaderPanelsHooksIfNeeded()
        installChatInputPanelHooksIfNeeded()
    }
}
