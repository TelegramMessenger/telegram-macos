import Foundation
import LoomTelegramAPI
import LoomUI
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramEngineBackend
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
    public static var sponsoredHistory: (any AccountContextProtocol, EnginePeer.Id) -> (messages: Signal<(Int32?, [EngineMessage]), NoError>, actions: LoomSponsoredActions) = { context, peerId in
        ((context as? any LoomAppDataAccountProviding)?.loomAppData.sponsoredHistory(peerId)).map { ($0.messages |> map { ($0.0, $0.1.map(EngineMessage.init)) }, $0.actions) }
            ?? (.never(), LoomSponsoredActions(viewed: { _ in }, opened: { _, _ in }, removed: { _ in }))
    }
    public static func showForwardPicker(_ context: any AccountContextProtocol, _ messages: [EngineMessage], _ getMessages: @escaping ([EngineMessage.Id], Bool) -> Signal<[EngineMessage], NoError>, analyticsContext: AnalyticsContext, entry: AnalyticsFlows.ChatForwardPicker.EntryPoint?, journey: AnalyticsForwardPickerJourney?) {
        let raw = messages.map { $0._asMessage() }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext).restricting(messages: raw)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let lookup = { (ids: [EngineMessage.Id], album: Bool) in
            var lookupOrigin = origin
            for id in ids { lookupOrigin = lookupOrigin.restricting(peerId: id.peerId) }
            let presentation = lookupOrigin.beginPresentation()
            defer { presentation.end() }
            return lookupOrigin.preservingPresentation(getMessages(ids, album) |> mapToSignal { messages in
                let raw = messages.map { $0._asMessage() }
                let resultOrigin = lookupOrigin.restricting(messages: raw)
                return resultOrigin.preservingPresentation(.single(raw))
            })
        }
        journey?.restrict(to: origin)
        let tracking = journey ?? entry.map { AnalyticsForwardPickerJourney(context: origin, entry: $0) }
        guard let modal = LoomScreens.modal("share.modal", context: context, native: ["request": ShareRequest.forward(raw, lookup: lookup), "analyticsContext": origin, "forwardJourney": tracking as Any]) else {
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
    public typealias PeerInfoRoute = (LoomScreenController?, any AccountContextProtocol, EnginePeer.Id, ThreadInfo?, PeerExpiringStoryListContext?, PeerMediaCollectionMode?, Int32?, AnalyticsContext) -> Void
    public static var pushPeerInfo: PeerInfoRoute = { _, _, _, _, _, _, _, _ in }
    public static func pushPeerInfoObserved(_ source: LoomScreenController?, _ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, _ thread: ThreadInfo?, _ stories: PeerExpiringStoryListContext?, _ mode: PeerMediaCollectionMode?, _ album: Int32?, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, peerId, inherited: analyticsContext) { pushPeerInfo(source, context, peerId, thread, stories, mode, album, $0) }
    }
    public static var showSingleStory: (any AccountContextProtocol, EngineStoryId, StoryInitialIndex?, (() -> Void)?, AnalyticsContext) -> Void = { _, _, _, _, _ in }
    public static func showSingleStoryObserved(_ context: any AccountContextProtocol, _ storyId: EngineStoryId, _ initialId: StoryInitialIndex?, _ emptyCallback: (() -> Void)?, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, storyId.peerId, inherited: analyticsContext) { showSingleStory(context, storyId, initialId, emptyCallback, $0) }
    }
    public static func showStoriesObserved(_ context: any AccountContextProtocol, _ isHidden: Bool, _ initialId: StoryInitialIndex?, _ singlePeer: Bool, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, initialId?.peerId ?? context.peerId, inherited: analyticsContext) { context.showStories(initialId, isHidden: isHidden, singlePeer: singlePeer, analyticsContext: $0) }
    }
    public static var restoreInlineAudioPlayer: (LoomNavigationHost, APController, any AccountContextProtocol, @escaping (APController) -> Void) -> Void = { _, _, _, _ in }
    public typealias PreviewSender = ([URL], ChatInteraction, Bool, Updated_ChatTextInputState?, AnalyticsContext, AnalyticsMediaJourney?, @escaping () -> Bool, @escaping () -> ModalMorphRegion?) -> Void
    public static var showPreviewSender: PreviewSender = { _, _, _, _, _, journey, _, _ in journey?.discard() }
    public static var requestOrJoinGroupCall: (any AccountContextProtocol, EnginePeer.Id?, EnginePeer.Id, CachedChannelData.ActiveCall?, GroupCallInfo?, String?, InternalGroupCallReference?) -> Signal<Void, NoError> = { _, _, _, _, _, _, _ in .complete() }
    public static var createVoiceChat: (any AccountContextProtocol, EnginePeer.Id, Bool) -> Void = { _, _, _ in }
    public static var getGroupCallPanelData: (any AccountContextProtocol, EnginePeer.Id) -> Signal<GroupCallPanelData?, NoError> = { _, _ in .single(nil) }
    public static var addForumMembers: ((any AccountContextProtocol, EnginePeer.Id) -> Disposable)? = nil
    public static var makeForumSidebarRows: ((any AccountContextProtocol, @escaping (Int64?, EngineMessage.Id?) -> Void) -> any ForumSidebarRowsContent)? = nil
    public static var createGroupDirectly: (any AccountContextProtocol, [EnginePeer.Id]) -> Void = { _, _ in }

    public static func install() {
        installChatCoreHooksIfNeeded()
        installChatHeaderPanelsHooksIfNeeded()
        installChatInputPanelHooksIfNeeded()
    }
}
