import AppAnalytics
import ChatModeTypes
import FeatureNavigation
import Foundation
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import PlatformServices
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

func shareOpenDestination(context: any AccountContextProtocol, peer: Peer, threadId: Int64?, initialAction: ChatInitialAction, origin: AnalyticsContext?) -> Signal<Bool, NoError> {
    let navigation = context.bindings.rootNavigation(), hooks = ShareUIHooks.shared
    let ready: Signal<Bool, NoError>
    if let threadId { ready = hooks.openForumTopic(threadId, peer.id, context, initialAction, peer.isMonoForum, origin) |> filter { $0 } } else {
        hooks.clearChatSelection(navigation)
        let authorized: Signal<Bool, NoError> = hooks.hasChatController(navigation, peer.id) ? .single(true) : AppActions.perform(.featureConfirmLockdownChatExtendedSignal, context, peer.id) ?? .single(false)
        ready = authorized |> take(1) |> deliverOnMainQueue |> mapToSignal { confirmed in
            guard confirmed else { return .single(false) }
            let presentation = origin?.beginPresentation(); defer { presentation?.end() }
            guard let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peer.id.toInt64()))], native: ["action": initialAction as Any]) as? LoomScreenController else { return .complete() }
            if let origin { hooks.inheritChatAnalyticsContext(chat, origin) }
            LoomScreens.open(chat, in: navigation)
            return chat.ready.get() |> filter { $0 }
        }
    }
    let result = shareFirstResult(ready, or: false)
    return origin?.preservingPresentation(result) ?? result
}

final class ShareHost: LoomShareHost, LoomBoundLibrary {
    private struct TopicIcon { let fileId: Int64?, title: String, iconColor: Int32, isGeneral: Bool }
    private enum PerformOutcome: String { case done, incomplete, cancelled, restricted }

    let share: ShareObject, presentation: TelegramPresentationTheme?, origin: AnalyticsContext, avatars: any LoomPeerAvatarSource
    var context: any AccountContextProtocol { share.context }
    fileprivate weak var screen: LoomScreenController?
    private let completion: ((Bool) -> Void)?, resultCompletion: ((SharePickerResult) -> Void)?, recipientAction = SharePickerAction()
    private var analyticsShareJourney: AnalyticsShareJourney?, analyticsForwardJourney: AnalyticsForwardPickerJourney?, commentAssistant: (any ShareCommentAssistant)?
    private var scheduleRepeatPeriod: Int32?
    private var pickerClosed = false, success = false, deliveryResult: SharePickerResult?, topicIcons: [String: TopicIcon] = [:]
    private weak var mentionAnchor: LoomPresentationHost?
    private var emojiCallback: ((String, String?) -> Void)?, mentionCallback: ((String, Value) -> Void)?
    private var activeTheme: TelegramPresentationTheme { presentation ?? theme }

    private static let navigations: [String: AnalyticsForwardPickerJourney.Navigation] = ["forum": .forum, "community": .community, "back": .back]
    private static let activations: [String: AnalyticsForwardPickerJourney.Spec.Activation] = ["rowAction": .rowAction, "returnKey": .returnKey, "sendButton": .sendButton, "sendMenu": .sendMenu, "numberShortcut": .numberShortcut, "savedMessagesShortcut": .savedMessagesShortcut]
    private static let blockers: [String: AnalyticsShareJourney.Spec.LastBlocker] = ["slowModeWait": .slowModeWait, "slowModeComment": .slowModeComment, "pendingMessages": .pendingMessages]
    private static let forwardResultMap: [ForwardMessagesResult: (AnalyticsForwardPickerJourney.Spec.Result, SharePickerResult, Bool)] = [
        .draftPrepared: (.draftPrepared, .draftPrepared, true), .destinationReady: (.destinationReady, .destinationReady, true), .accepted: (.accepted, .accepted, true),
        .partiallyAccepted: (.partiallyAccepted, .partiallyAccepted, false), .rejected: (.rejected, .rejected, false), .sourceUnavailable: (.sourceUnavailable, .sourceUnavailable, false),
        .targetUnavailable: (.targetUnavailable, .targetUnavailable, false), .acceptanceUnknown: (.acceptanceUnknown, .unknown, false), .completionUnknown: (.acceptanceUnknown, .unknown, false),
    ]
    private static let shareResultMap: [SharePickerResult: AnalyticsShareJourney.Result] = [.accepted: .accepted, .partiallyAccepted: .partiallyAccepted, .rejected: .rejected, .unknown: .unknown]

    init(share: ShareObject, presentation: TelegramPresentationTheme?, origin: AnalyticsContext, completion: ((Bool) -> Void)?, resultCompletion: ((SharePickerResult) -> Void)?, forwardJourney: AnalyticsForwardPickerJourney?, shareJourney: AnalyticsShareJourney?) {
        (self.share, self.presentation, self.origin, self.completion, self.resultCompletion) = (share, presentation, origin, completion, resultCompletion)
        let preview = (share as? ShareObjectPrefill)?.previewImage.map { image in LoomChainedImageSource(.exact("share:preview"), fallback: nil) { _, _, _, _, update in update(image, false); return nil } }
        self.avatars = LeftSidebar.folderImages(share.context, fallback: preview)
        origin.withPresentation {
            if let forwardJourney { if share is ForwardMessagesObject { forwardJourney.restrict(to: origin); analyticsForwardJourney = forwardJourney; forwardJourney.pickerOpened() } else { forwardJourney.discard() } }
            if let shareJourney { if share is ShareDeliveryProviding { analyticsShareJourney = shareJourney; shareJourney.pickerOpened() } else { shareJourney.discard() } }
            commentAssistant = ShareUIHooks.installed?.makeCommentAssistant(share.context, presentation, origin, { [weak self] t, f in self?.emojiCallback?(t, f) }, { [weak self] t, a in self?.mentionCallback?(t, ChatTextRecords.records(a)) })
        }
    }

    convenience init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let share: ShareObject
        if let object: ShareObject = arguments.native("share") { share = object }
        else if let request: ShareRequest = arguments.native("request") { share = shareObject(request, context: context, origin: arguments.native("analyticsContext")) }
        else if let picture: ShareImage = arguments.native("image") { share = ShareImageObject(context, image: picture.data, link: picture.link) }
        else if let link = arguments.state["link"]?.asString { share = ShareLinkObject(context, link: link, text: arguments.state["linkText"]?.asString, defaultSelectedIds: arguments.native("defaultSelectedIds") ?? []) }
        else if let messages: [Message] = arguments.native("forward") { share = ForwardMessagesObject(context, messages: messages, emptyPerformOnClose: arguments.state["emptyOnClose"]?.isTruthy == true) }
        else if let user: TelegramUser = arguments.native("contact") { share = ShareContactObject(context, user: user) }
        else if let prepared: PreparedInlineMessage = arguments.native("prepared") { share = ShareChatContextResult(context, preparedMessage: prepared) }
        else { return nil }
        let preparedResult: ((String) -> Void)? = arguments.native("preparedResult")
        var origin = shareAnalyticsContext(context, inherited: arguments.native("analyticsContext") ?? (share as? ForwardMessagesObject)?.forwardingAnalyticsContext)
        if !origin.isExcluded, origin.scope != nil, let forward = share as? ForwardMessagesObject { origin = shareAnalyticsContext(context, inherited: forward.forwardingAnalyticsContext) }
        if let delivery = share as? ShareDeliveryProviding { origin = delivery.sharingAnalyticsContext(origin) }
        self.init(share: share, presentation: arguments.native("presentation"), origin: origin, completion: arguments.native("completion"), resultCompletion: preparedResult.map { send in { send($0.rawValue) } }, forwardJourney: arguments.native("forwardJourney"), shareJourney: arguments.native("shareJourney"))
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let isShare = share is ShareDeliveryProviding || share is ShareStoryObject || share is ReplyForwardMessageObject || share is ForwardMessagesObject, prefill = share as? ShareObjectPrefill
        screen.environment = presentation.flatMap(InputDataUIHooks.shared.loomEnvironment)
        if !share.hasCaptionView && share.hasInteraction { screen.buttonTitle = share.interactionOk }
        (screen.layers, screen.images) = (makeTopicLayers(), avatars)
        screen.meta["analytics"] = .string((isShare ? AnalyticsScreen.sharePeerPicker : .appPeerPicker).rawValue)
        screen.state.merge([
            "hasLink": .bool(share.hasLink), "hasFolders": .bool(share.hasFolders), "hasCaptionView": .bool(share.hasCaptionView),
            "blockCaptionView": .bool(share.blockCaptionView), "multipleSelection": .bool(share.multipleSelection), "mutableSelection": .bool(share.mutableSelection),
            "alwaysEnableDone": .bool(share.alwaysEnableDone), "selectTopics": .bool(share.selectTopics), "canSelectCommunity": .bool(share.canSelectCommunity),
            "isForward": .bool(share is ForwardMessagesObject), "limit": .int(share.limit ?? 0), "placeholderKey": .string(share.searchPlaceholderKey),
            "comment": .string((share as? ShareLinkObject)?.text ?? prefill?.initialComment ?? ""),
            "preview": .bool(prefill?.previewImage != nil), "hasDefaultSelection": .bool(!share.defaultSelectedIds.isEmpty), "messagesCount": .int(share.messagesCount),
            "autoremove": (share as? ShareAutoDeletionPicker).map { .int(Int($0.autoDeletionTimeout)) } ?? .null,
        ]) { opened, _ in opened }
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("share.host") { self }
        origin.apply(to: screen)
        let lifetime = origin.beginPresentation()
        screen.hostModal?.onDeinit = { lifetime.end() }
    }

    func close() { handleClose() }
    deinit { recipientAction.close(); commentAssistant?.close(); mentionAnchor?.removeFromSuperview() }

    func makeTopicLayers() -> LoomHostedLayerFactory {
        { [weak self] element in
            guard let self, element.style.image.hasPrefix("share:topic:"), let spec = self.topicIcons[String(element.style.image.dropFirst("share:topic:".count))] else { return nil }
            let layer: InlineStickerItemLayer
            if let fileId = spec.fileId { layer = InlineStickerItemLayer(account: self.context.account, inlinePacksContext: self.context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: element.frame.size, playPolicy: .framesCount(1)) }
            else if let file = TelegramUtilsHooks.shared.topicFile?(spec.title, spec.iconColor, spec.isGeneral) { layer = InlineStickerItemLayer(account: self.context.account, file: file, size: element.frame.size, playPolicy: .playCount(2)) }
            else { return nil }
            return LoomAnimatedEmoji(layer)
        }
    }

    var shareHasFolders: Bool { share.hasFolders }
    var shareHasLink: Bool { share.hasLink }
    var shareIsSelectCallback: Bool { share is SelectCallbackObject }
    var shareIsDelivery: Bool { share is ShareDeliveryProviding }
    var shareDefaultSelectedIds: [Int64] { share.defaultSelectedIds.map { $0.toInt64() } }
    var shareExcludedPeerIds: Set<Int64> { Set(share.excludePeerIds.map { $0.toInt64() }) }
    var shareTopItems: (topSeparator: String, bottomSeparator: String, selectable: Bool, items: [(peer: Any, status: String?)])? {
        share.additionTopItems.map { ($0.topSeparator, $0.bottomSeparator, $0.selectable, $0.items.map { ($0.peer, $0.status) }) }
    }
    var shareAIFolderId: Int32 { ShareAITargets.folderId }
    var shareAIFolderTitle: String { L.shareAITargets.aiAgents }

    func shareObserveAITargets(_ update: @escaping ([(id: Int32, title: String, status: String, peer: Any, date: Int32, badge: Bool)]) -> Void) -> () -> Void {
        let signal: Signal<[ShareAITarget], NoError> = shareAIContent(share) != nil ? (ShareAITargets.list?(context) ?? .single([])) : .single([])
        return signal.start(next: { update($0.map { ($0.id, $0.title, $0.status, $0.peer, $0.date, $0.badge) }) }).dispose
    }
    func shareFilterId(_ filter: Any) -> Int32 { (filter as? ChatListFilter)?.sidebarId ?? 0 }
    func shareCanDisplayPeer(_ peer: Any) -> Bool { (peer as? Peer).map { canDisplaySharePeer($0, share: share) } ?? false }
    func shareCanPerformToCommunityChild(_ peer: Any) -> Bool { (peer as? Peer).map(share.possibilityPerformTo) ?? false }
    func shareFormatPresence(_ view: Any) -> Any? { (view as? PeerView).map { stringStatus(for: $0, context: context, theme: .init(activeTheme.colors)) } }
    func sharePeerDisplay(_ peer: Any, rendered: Any?, presence: Any?, autoDeletion: Int32?) -> (title: String, tokenTitle: String, status: String, statusActive: Bool, isForum: Bool, countsTowardLimit: Bool) {
        guard let peer = peer as? Peer else { return ("", "", "", false, false, true) }
        let renderedPeer = rendered as? RenderedPeer, colors = activeTheme.colors
        let statusResult: PeerStatusStringResult? = (presence as? PeerStatusStringResult) ?? (presence as? String).map { PeerStatusStringResult(title: peer.displayTitle, status: $0, theme: .init(titleColor: colors.text, statusColor: colors.grayText)) }
        let title = peer.isMonoForum ? (renderedPeer?.chatOrMonoforumMainPeer?.displayTitle ?? peer.displayTitle) : peer.displayTitle
        let status = share.statusString(peer, presence: statusResult, autoDeletion: autoDeletion) ?? ""
        let active = share.showsPresence && statusResult?.status.isEmpty == false && statusResult?.statusColor == colors.accent
        let isForum = peerIsChannelForum(peer) || (peer.groupAccess.canManageDirect && peer.isMonoForum)
        return (title, peer.compactDisplayTitle, status, active, isForum, peer.id.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace)
    }
    func shareFilterStrangers(_ remote: [Any], query: String) -> [Any] {
        let hidden = FeatureHiddenChatsHooks.context(for: context.account).current
        return remote.compactMap { $0 as? RenderedPeer }.filter { r in
            guard let peer = r.peer, hidden.showsAsStranger(peer, query: query) else { return false }
            return canDisplaySharePeer(FeatureHiddenChatsHooks.strangerPeer(peer), share: share)
        }
    }
    func shareIsSavedMessagesQuery(_ query: String) -> Bool { query.isSavedMessagesText }
    func shareUpdateAvatars(_ peers: [Any]) { avatars.update(peers.compactMap { $0 as? Peer }) }
    func shareRegisterTopicIcon(key: String, fileId: Int64?, title: String, iconColor: Int32, isGeneral: Bool) { topicIcons[key] = TopicIcon(fileId: fileId, title: title, iconColor: iconColor, isGeneral: isGeneral) }
    func shareSearchUsed() { analyticsForwardJourney?.searchUsed(if: true) }
    func shareCopyLink() { share.shareLink() }
    func shareLimitReached() { share.limitReached() }
    func shareNavigated(_ kind: String) { if let nav = Self.navigations[kind] { analyticsForwardJourney?.navigated(nav) } }
    func shareResetPending() { recipientAction.reset() }
    func sharePremiumRequired(peerId: Int64, text: String, button: String) {
        guard !pickerClosed else { return }
        let actionOrigin = shareAnalyticsContext(context, inherited: origin, restricting: [PeerId(peerId)]), lifetime = actionOrigin.beginPresentation(), consumed = Atomic(value: false)
        analyticsShareJourney?.blocked(.premiumRequired); analyticsForwardJourney?.blocked(.premiumRequired)
        LoomAppUI.toast(text, button: button, for: context.window) { [weak self] _ in
            withExtendedLifetime(lifetime) { if let self, !self.pickerClosed, !consumed.swap(true) { self.context.showPremium(analyticsContext: actionOrigin) } }
        }
    }
    func shareSendToAI(targetId: Int32, comment: String) -> Bool {
        guard !pickerClosed, let content = shareAIContent(share), let send = ShareAITargets.send else { return false }
        send(context, targetId, content, comment); return true
    }
    func sharePickScheduleDate(_ done: @escaping (Int) -> Void) {
        AppActions.perform(.featureSelectDate, context, (context.window, nil, nil, .schedule(context.peerId), nil, { [weak self] date, period in self?.scheduleRepeatPeriod = period; done(Int(date.timeIntervalSince1970)) }, nil, nil))
    }
    func shareShowEmoji(elementId: String, call: LoomCall, picked: @escaping (String, String?) -> Void) {
        guard let view = call.origin as? LoomView, let element = view.element(id: elementId), let emoji = commentAssistant?.emojiController else { return }
        emojiCallback = picked; let rect = view.rect(of: element); LoomPopovers.show(emoji, in: view, rect: { rect })
    }
    func shareTooltip(elementId: String, text: String, target: String?, call: LoomCall) {
        guard let view = call.origin as? LoomView, let element = view.element(id: elementId) else { return }
        if element.kind == .tokenField {
            guard let tokenId = target.flatMap(Int64.init), let rect = view.tokenRect(element, token: tokenId) else { return }
            LoomTooltip.show(at: .init(view: view, rect: rect), text: text)
        } else { LoomTooltip.show(at: .init(view: view, rect: view.rect(of: element)), text: text) }
    }
    func shareUpdateMentions(text: String, entities: Value, peerIds: [Int64], anchorId: String, call: LoomCall, picked: @escaping (String, Value) -> Void) {
        guard let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: anchorId) else { return }
        mentionCallback = picked; mentionAnchor = anchor
        let groups = peerIds.compactMap { avatars.peer(PeerId($0)) }.filter { $0.isGroup || $0.isSupergroup }
        commentAssistant?.updateMentions(state: ChatTextRecords.state(text, entities), groupPeers: groups, in: view, anchor: anchor)
    }

    private func runRecipientAction<Outcome>(origin actionOrigin: AnalyticsContext, request: @escaping () -> Signal<Outcome, String>, onNext: @escaping (Outcome) -> Void, replyStatus: @escaping (String) -> Void) {
        switch recipientAction.start(context: actionOrigin, request: request, next: { [weak self] in if self?.pickerClosed == false { onNext($0) } }, error: { [weak self] err in
            guard let self, !self.pickerClosed else { return }
            let lifetime = actionOrigin.beginPresentation()
            LoomAppUI.info(err, for: self.context.window) { _ in withExtendedLifetime(lifetime) {} }; replyStatus("error")
        }, completed: { [weak self] in if self?.pickerClosed == false { replyStatus("failed") } }) {
        case .started: break; case .busy: replyStatus("busy"); case .closed, .cancelled: replyStatus("cancelled")
        }
    }

    func shareSelectRecipient(peerId: Int64, threadId: Int64?, comment: String, entities: Value, activation: String, paidStars: [Int64: Int64], balance: Int64?, reply: @escaping (String) -> Void) {
        guard !pickerClosed else { reply("cancelled"); return }
        share.withoutSound = false; share.scheduleDate = nil; share.scheduleRepeatPeriod = nil
        let pid = PeerId(peerId), state = ChatTextRecords.state(comment, entities), act = Self.activations[activation]
        let prices = Dictionary(uniqueKeysWithValues: paidStars.map { (PeerId($0.key), StarsAmount(value: $0.value, nanos: 0)) })
        let actionOrigin = shareAnalyticsContext(context, inherited: origin, restricting: [pid])
        runRecipientAction(origin: actionOrigin, request: { [weak self] () -> Signal<PerformOutcome, String> in
            guard let self, !self.pickerClosed else { return .single(.cancelled) }
            let run: ([PeerId: StarsAmount]) -> Signal<PerformOutcome, String> = { [weak self] paid in
                guard let self, !self.pickerClosed else { return .single(.cancelled) }
                return self.performShare(to: [pid], threadId: threadId, comment: state, sendPaidMessageStars: paid, analyticsContext: actionOrigin, activation: act)
            }
            guard self.share is ShareDeliveryProviding else { return run([:]) }
            return self.confirmPayment(prices, comment: state, origin: actionOrigin, balance: balance, cancelled: .cancelled, perform: run)
        }, onNext: { [weak self] outcome in
            if outcome == .done { self?.success = true } else if outcome == .incomplete { self?.success = false }
            reply(outcome.rawValue)
        }, replyStatus: reply)
    }

    func shareSubmit(peerIds: [Int64], threadIds: [Int64: Int64], comment: String, entities: Value, mode: String, scheduleTimestamp: Int, activation: String, paidStars: [Int64: Int64], blocked: (failedIds: [String], target: String, targetId: String, waitSeconds: Int32?, blocker: String)?, restrictionPeerIds: [Int64], balance: Int64?, reply: @escaping (Value) -> Void) {
        guard !pickerClosed else { reply(.record(["status": .string("cancelled")])); return }
        let ids = peerIds.map(PeerId.init), state = ChatTextRecords.state(comment, entities), act = Self.activations[activation]
        for (k, v) in threadIds { share.threadIds[PeerId(k)] = v }
        share.withoutSound = (mode == "silent")
        share.scheduleDate = (mode == "schedule" && scheduleTimestamp > 0) ? Date(timeIntervalSince1970: TimeInterval(scheduleTimestamp)) : nil
        share.scheduleRepeatPeriod = share.scheduleDate == nil ? nil : scheduleRepeatPeriod
        let prices = Dictionary(uniqueKeysWithValues: paidStars.map { (PeerId($0.key), StarsAmount(value: $0.value, nanos: 0)) })
        var submitOrigin = shareAnalyticsContext(context, inherited: origin, restricting: ids)
        for pid in restrictionPeerIds { submitOrigin = submitOrigin.restricting(peerId: PeerId(pid)) }
        runRecipientAction(origin: submitOrigin, request: { [weak self] () -> Signal<Value, String> in
            guard let self, !self.pickerClosed else { return .complete() }
            self.analyticsShareJourney?.retryIfBlocked()
            return submitOrigin.withPresentation {
                if let blocked {
                    if let b = Self.blockers[blocked.blocker] { self.analyticsShareJourney?.blocked(b) }
                    return .single(.record(["status": .string("blocked"), "failedIds": .list(blocked.failedIds.map(Value.string)), "target": .string(blocked.target), "targetId": .string(blocked.targetId), "waitSeconds": blocked.waitSeconds.map { .int(Int($0)) } ?? .null]))
                }
                return self.confirmPayment(prices, comment: state, origin: submitOrigin, balance: balance, cancelled: .record(["status": .string("cancelled")])) { [weak self] paid in
                    guard let self, !self.pickerClosed else { return .complete() }
                    let singleThread = ids.count == 1 ? self.share.threadIds[ids[0]] : nil
                    return self.performShare(to: ids, threadId: singleThread, comment: state, sendPaidMessageStars: paid, analyticsContext: submitOrigin, activation: act) |> map { [weak self] result in
                        guard let self else { return .record(["status": .string("cancelled")]) }
                        if result == .done { self.commentAssistant?.emojiController?.closePopover(); self.success = true } else if result == .incomplete { self.success = false }
                        let toast = result == .done && !ids.isEmpty ? self.share.successText : ""
                        return .record(["status": .string(result.rawValue), "toast": .string(toast)])
                    }
                }
            }
        }, onNext: reply, replyStatus: { reply(.record(["status": .string($0)])) })
    }

    private func confirmPayment<Outcome>(_ prices: [PeerId: StarsAmount], comment: ChatTextInputState, origin: AnalyticsContext, balance: Int64?, cancelled: Outcome, perform: @escaping ([PeerId: StarsAmount]) -> Signal<Outcome, String>) -> Signal<Outcome, String> {
        let perMessage = prices.values.reduce(Int64(0)) { $0 + $1.value }
        let count = (share as? ShareDeliveryProviding)?.outgoingMessageCount(comment: comment) ?? (share.messagesCount + (comment.inputText.isEmpty ? 0 : 1))
        guard perMessage > 0, count > 0 else { return perform(prices) }
        let total = perMessage * Int64(count)
        guard let runtime = screen?.loomView?.runtime, runtime.handle("paymentQuote", [.int(prices.count), .int(Int(total)), .int(count)]),
              let header = runtime.value(of: "paymentHeader")?.asString, !header.isEmpty,
              let info = runtime.value(of: "paymentInfo")?.asString, !info.isEmpty,
              let ok = runtime.value(of: "paymentButton")?.asString, !ok.isEmpty else { return .single(cancelled) }
        analyticsShareJourney?.paymentConfirmationOpened()
        return origin.preservingPresentation(sharePickerConfirmation(context: origin, window: context.window, header: header, information: info, ok: ok))
            |> afterDisposed { [j = analyticsShareJourney] in j?.paymentConfirmationEnded() } |> castError(String.self)
            |> mapToSignal { [weak self] confirmed -> Signal<Outcome, String> in
                guard let self, !self.pickerClosed else { return .single(cancelled) }
                return origin.withPresentation {
                    self.analyticsShareJourney?.paymentConfirmationResolved(confirmed: confirmed)
                    guard confirmed else { return .single(cancelled) }
                    if let current = self.context.starsContext.currentState?.balance.value ?? balance, current < total {
                        self.analyticsShareJourney?.blocked(.insufficientBalance); self.analyticsShareJourney?.topUpOpened()
                        self.context.showStars(.buy(amount: total), analyticsContext: origin)
                        return .single(cancelled)
                    }
                    return perform(prices)
                }
            }
    }

    private func performShare(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext, activation: AnalyticsForwardPickerJourney.Spec.Activation?) -> Signal<PerformOutcome, String> {
        if let reply = share as? ReplyForwardMessageObject, let peerId = peerIds.first {
            return reply.openReply(to: peerId, threadId: threadId, origin: analyticsContext) |> map { $0 ? .done : .restricted } |> castError(String.self)
        }
        if let forward = share as? ForwardMessagesObject, peerIds.count == 1, let peerId = peerIds.first, !forward.sendsDirectly {
            let restricted = analyticsContext.restricting(peerId: peerId), journey = analyticsForwardJourney
            return restricted.withPresentation {
                let ended = journey?.beginSubmission(topic: threadId != nil, activation: activation)
                let outcome = restricted.preservingPresentation(forward.performObserved(to: peerId, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars))
                    |> mapToSignal { [weak self] result -> Signal<PerformOutcome, String> in
                        guard let self, !self.pickerClosed else { return .complete() }
                        return restricted.withPresentation {
                            guard let (jr, pr, ok) = Self.forwardResultMap[result] else { journey?.blocked(.pollRestriction); return .complete() }
                            journey?.complete(jr); self.deliveryResult = pr; return .single(ok ? .done : .incomplete)
                        }
                    } |> mapError { journey?.operationFailed(); return $0 } |> afterDisposed { ended?() }
                return shareFirstResult(outcome, or: .restricted)
            }
        }
        if let delivery = share as? ShareDeliveryProviding {
            var restricted = delivery.sharingAnalyticsContext(analyticsContext)
            for pid in peerIds { restricted = restricted.restricting(peerId: pid) }
            let journey = analyticsShareJourney
            return restricted.withPresentation {
                journey?.submitted()
                return delivery.performWithResults(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: restricted)
                    |> map { [weak self] results in
                        guard let self, !self.pickerClosed else { return .cancelled }
                        let result = SharePickerResult(deliveries: results); self.deliveryResult = result
                        if let mapped = Self.shareResultMap[result] { journey?.complete(mapped) } else { journey?.discard() }
                        return result == .accepted ? .done : .incomplete
                    } |> afterDisposed { journey?.submissionEnded() }
            }
        }
        return Signal { [weak self] sub in
            guard let self, !self.pickerClosed else { sub.putCompletion(); return EmptyDisposable }
            return analyticsContext.withPresentation {
                let signal = self.share.perform(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars)
                guard !self.pickerClosed else { sub.putCompletion(); return EmptyDisposable }
                return analyticsContext.preservingPresentation(signal).start(error: sub.putError, completed: { sub.putNext(.done); sub.putCompletion() })
            }
        }
    }

    func handleClose() {
        guard !pickerClosed else { return }
        pickerClosed = true
        origin.withPresentation {
            if deliveryResult == nil { analyticsShareJourney?.cancel(); analyticsForwardJourney?.cancel() }
            recipientAction.close(); commentAssistant?.close()
            if let anchor = mentionAnchor, let view = anchor.superview as? LoomView { commentAssistant?.clearMentions(in: view, anchor: anchor, animated: false) }
            mentionAnchor?.removeFromSuperview(); mentionAnchor = nil
            if share.emptyPerformOnClose, !success { _ = share.perform(to: [], threadId: nil).start() }
            resultCompletion?(deliveryResult ?? (success ? .dispatched : .cancelled))
            completion?(success)
        }
    }
}
