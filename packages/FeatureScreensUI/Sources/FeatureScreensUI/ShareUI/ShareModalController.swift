import ChatCore
import AppAnalytics
import ChatModeTypes
import FeatureNavigation
import HiddenChats
import Foundation
import InlineStickerLayer
import InputDataUI
import InputView
import LoomApp
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

func clearChatSelection(_ navigation: LoomNavigationHost) { chatSession(navigation.controller)?.chatInteraction.update { $0.withoutSelectionState() } }

func shareOpenDestination(context: any AccountContextProtocol, peer: EnginePeer, threadId: Int64?, initialAction: ChatInitialAction, origin: AnalyticsContext?, chosen: ((Bool) -> Void)?) -> Signal<Bool, NoError> {
    let navigation = context.bindings.rootNavigation()
    let ready: Signal<Bool, NoError>
    if let threadId {
        var isOpened = chatSession(navigation.controller).map { $0.chatLocation.peerId == peer.id && $0.chatLocation.threadId == threadId } == true
        chosen?(true)
        ready = ShareUIHooks.openForumTopic(threadId, peer.id, context, initialAction, peer.isMonoForum, origin) |> filter { $0 } |> deliverOnMainQueue
            |> beforeNext { _ in isOpened = true } |> afterDisposed { if !isOpened { chosen?(false) } }
    } else {
        clearChatSelection(navigation)
        let authorized: Signal<Bool, NoError> = navigation.stack.contains(where: { chatSession($0)?.chatInteraction.peerId == peer.id }) ? .single(true) : AppActions.perform(.featureConfirmLockdownChatExtendedSignal, context, peer.id) ?? .single(false)
        ready = authorized |> take(1) |> deliverOnMainQueue |> mapToSignal { confirmed in
            guard confirmed else { return .single(false) }
            chosen?(true)
            let presentation = origin?.beginPresentation(); defer { presentation?.end() }
            guard let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peer.id.toInt64()))], native: ["action": initialAction as Any]) as? LoomScreenController else { return .complete() }
            if let origin { chatSession(chat)?.inheritAnalyticsContext(origin) }
            LoomScreens.open(chat, in: navigation)
            return chat.ready.get() |> filter { $0 }
        }
    }
    let result = shareFirstResult(ready, or: false)
    return origin?.preservingPresentation(result) ?? result
}

final class ShareHost: LoomBoundLibrary, LoomPageBackend {
    struct TopicIcon { let fileId: Int64?, title: String, iconColor: Int32, isGeneral: Bool }
    private enum PerformOutcome: String { case done, incomplete, cancelled, restricted }

    let share: ShareObject, presentation: TelegramPresentationTheme?, origin: AnalyticsContext, avatars: any LoomPeerAvatarSource
    var context: any AccountContextProtocol { share.context }
    fileprivate weak var screen: LoomScreenController?
    private let completion: ((Bool) -> Void)?, resultCompletion: ((SharePickerResult) -> Void)?, recipientAction = SharePickerAction()
    private var analyticsShareJourney: AnalyticsShareJourney?, commentAssistant: (any ShareCommentAssistant)?
    private(set) var analyticsForwardJourney: AnalyticsForwardPickerJourney?
    private var scheduleRepeatPeriod: Int32?
    private var pickerClosed = false, success = false, deliveryResult: SharePickerResult?
    var topicIcons: [String: TopicIcon] = [:], filtersById: [Int32: ChatListFilter] = [0: .allChats], communityChildPeerIds: [EnginePeer.Id: Set<EnginePeer.Id>] = [:]
    private let pendingAction = MetaDisposable(), copyLinkDisposable = MetaDisposable()
    private weak var mentionAnchor: LoomPresentationHost?
    private var mentionCallback: ((String, Value) -> Void)?
    var activeTheme: TelegramPresentationTheme { presentation ?? theme }

    private static let navigations: [String: AnalyticsForwardPickerJourney.Navigation] = ["forum": .forum, "community": .community, "back": .back]
    private static let activations: [String: AnalyticsForwardPickerJourney.Spec.Activation] = ["rowAction": .rowAction, "returnKey": .returnKey, "sendButton": .sendButton, "sendMenu": .sendMenu, "numberShortcut": .numberShortcut, "savedMessagesShortcut": .savedMessagesShortcut]
    private static let blockers: [String: AnalyticsShareJourney.Spec.LastBlocker] = ["slowModeWait": .slowModeWait, "slowModeComment": .slowModeComment, "pendingMessages": .pendingMessages]
    private static let forwardResultMap: [ChatHistoryForwardResult: (AnalyticsForwardPickerJourney.Spec.Result, SharePickerResult, Bool)] = [
        .draftPrepared: (.draftPrepared, .draftPrepared, true), .destinationReady: (.destinationReady, .destinationReady, true), .accepted: (.accepted, .accepted, true),
        .partiallyAccepted: (.partiallyAccepted, .partiallyAccepted, false), .rejected: (.rejected, .rejected, false), .sourceUnavailable: (.sourceUnavailable, .sourceUnavailable, false),
        .targetUnavailable: (.targetUnavailable, .targetUnavailable, false), .acceptanceUnknown: (.acceptanceUnknown, .unknown, false), .completionUnknown: (.acceptanceUnknown, .unknown, false),
    ]
    private static let shareResultMap: [SharePickerResult: AnalyticsShareJourney.Spec.Result] = [.accepted: .accepted, .partiallyAccepted: .partiallyAccepted, .rejected: .rejected, .unknown: .acceptanceUnknown]

    init(share: ShareObject, presentation: TelegramPresentationTheme?, origin: AnalyticsContext, completion: ((Bool) -> Void)?, resultCompletion: ((SharePickerResult) -> Void)?, forwardJourney: AnalyticsForwardPickerJourney?, shareJourney: AnalyticsShareJourney?) {
        (self.share, self.presentation, self.origin, self.completion, self.resultCompletion) = (share, presentation, origin, completion, resultCompletion)
        let preview = (share as? ShareImageObject)?.previewImage.map { image in LoomChainedImageSource(.exact("share:preview"), fallback: nil) { _, _, _, _, update in update(image, false); return nil } }
        self.avatars = LeftSidebar.folderImages(share.context, fallback: preview)
        origin.withPresentation {
            if let forwardJourney { if share is ForwardMessagesObject { forwardJourney.restrict(to: origin); analyticsForwardJourney = forwardJourney; forwardJourney.pickerOpened() } else { forwardJourney.discard() } }
            if let shareJourney { if share is ShareDeliveryObject { analyticsShareJourney = shareJourney; shareJourney.pickerOpened() } else { shareJourney.discard() } }
            commentAssistant = ShareUIHooks.makeCommentAssistant(share.context, presentation, origin, { [weak self] t, a in self?.mentionCallback?(t, ChatTextRecords.records(a)) })
        }
    }

    convenience init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let share: ShareObject
        if let object: ShareObject = arguments.native("share") { share = object }
        else if let request: ShareRequest = arguments.native("request") { share = shareObject(request, context: context, origin: arguments.native("analyticsContext")) }
        else if let picture: ShareImage = arguments.native("image") { share = ShareImageObject(context, image: picture.data, link: picture.link) }
        else if let link = arguments.state["link"]?.asString { share = ShareLinkObject(context, link: link, text: arguments.state["linkText"]?.asString, defaultSelectedIds: arguments.native("defaultSelectedIds") ?? []) }
        else if let messages: [EngineRawMessage] = arguments.native("forward") { share = ForwardMessagesObject(context, messages: messages, options: arguments.native("forwardOptions") ?? .init(), chosen: arguments.native("forwarded")) }
        else if let user: TelegramUser = arguments.native("contact") { share = ShareContactObject(context, user: user) }
        else if let prepared: PreparedInlineMessage = arguments.native("prepared") { share = ShareChatContextResult(context, preparedMessage: prepared) }
        else { return nil }
        let preparedResult: ((String) -> Void)? = arguments.native("preparedResult")
        var origin = shareAnalyticsContext(context, inherited: arguments.native("analyticsContext") ?? (share as? ForwardMessagesObject)?.forwardingAnalyticsContext)
        if !origin.isExcluded, origin.scope != nil, let forward = share as? ForwardMessagesObject { origin = shareAnalyticsContext(context, inherited: forward.forwardingAnalyticsContext) }
        if let delivery = share as? ShareDeliveryObject { origin = delivery.sharingAnalyticsContext(origin) }
        self.init(share: share, presentation: arguments.native("presentation"), origin: origin, completion: arguments.native("completion"), resultCompletion: preparedResult.map { send in { send($0.rawValue) } }, forwardJourney: arguments.native("forwardJourney"), shareJourney: arguments.native("shareJourney"))
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let isShare = share is ShareDeliveryObject || share is ShareStoryObject || share is ReplyForwardMessageObject || share is ForwardMessagesObject, prefill = share as? ShareImageObject
        screen.environment = presentation.flatMap(InputDataUIHooks.loomEnvironment)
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
        _ = screen.hostObject("page") { self }
        origin.apply(to: screen)
        let lifetime = origin.beginPresentation()
        screen.hostModal?.onDeinit = { lifetime.end() }
    }

    deinit { pendingAction.dispose(); copyLinkDisposable.dispose(); recipientAction.close(); commentAssistant?.close(); mentionAnchor?.removeFromSuperview() }

    func makeTopicLayers() -> LoomHostedLayerFactory {
        { [weak self] element in
            guard let self, element.style.image.hasPrefix("share:topic:"), let spec = self.topicIcons[String(element.style.image.dropFirst("share:topic:".count))] else { return nil }
            let layer: InlineStickerItemLayer
            if let fileId = spec.fileId { layer = InlineStickerItemLayer(account: self.context.account, inlinePacksContext: self.context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: element.frame.size, playPolicy: .framesCount(1)) }
            else { layer = InlineStickerItemLayer(account: self.context.account, file: TelegramUtils.TopicIcon.file(title: spec.title, iconColor: spec.iconColor, isGeneral: spec.isGeneral), size: element.frame.size, playPolicy: .playCount(2)) }
            return LoomAnimatedEmoji(layer)
        }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let send: (String) -> (String) -> Void = { event in { call.send(event, [.string($0)]) } }
        switch action.fields {
        case let .shareCopyLink(event):
            guard !pickerClosed, share.hasLink else { call.send(event, [.bool(false)]); break }
            copyLinkDisposable.set((share.shareLink() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] copied in
                if self?.pickerClosed == false { call.send(event, [.bool(copied)]) }
            }))
        case .shareLimitReached: share.limitReached()
        case let .shareNavigated(kind): if let navigation = Self.navigations[kind] { analyticsForwardJourney?.navigated(navigation) }
        case .shareResetPending: pendingAction.set(nil); recipientAction.reset()
        case let .sharePremiumRequired(peerId, text, button): if let id = Int64(peerId) { requirePremium(EnginePeer.Id(id), text, button) }
        case let .shareSendToAI(event, target, comment):
            guard !pickerClosed, let id = Int32(exactly: target), let content = shareAIContent(share), let deliver = ShareAITargets.send else { send(event)("failed"); break }
            deliver(context, id, content, comment)
            send(event)("done")
        case let .sharePickScheduleDate(event, peerId):
            presentDateSelector(context: context, window: context.window, request: .schedule(EnginePeer.Id(Int64(peerId) ?? 0)), selectedAt: { [weak self] date, period in self?.scheduleRepeatPeriod = period; call.send(event, [.int(Int(date.timeIntervalSince1970))]) })
        case let .shareShowEmoji(field, anchor): if let view = call.origin as? any LoomPageView { commentAssistant?.showEmoji(in: view, field: field, anchor: anchor) }
        case let .shareTooltip(anchor, text, token): showTooltip(anchor, text, token, call)
        case let .shareUpdateMentions(event, comment, entities, selected, anchorId):
            guard let view = call.origin as? any LoomPageView, let anchor = view.popoverAnchor(id: anchorId) else { break }
            mentionCallback = { call.send(event, [.string($0), $1]) }
            mentionAnchor = anchor
            let groups = Self.peerIds(selected).compactMap(avatars.peer).compactMap { $0.isGroup || $0.isSupergroup ? $0.id : nil }
            commentAssistant?.updateMentions(state: ChatTextRecords.state(comment, .list(entities)), groupPeerIds: groups, in: view, anchor: anchor)
        case let .shareSelectRecipient(event, peerId, threadId, comment, entities, activation):
            guard let id = Int64(peerId).map(EnginePeer.Id.init) else { send(event)("failed"); break }
            let select = { [weak self] (paid: [EnginePeer.Id: StarsAmount], balance: Int64?) -> Void in
                self?.selectRecipient(id, threadId: Int64(threadId), comment: ChatTextRecords.state(comment, .list(entities)), activation: activation, prices: paid, balance: balance, reply: send(event))
            }
            guard share is ShareDeliveryObject else { select([:], nil); break }
            pendingAction.set((combineLatest(queue: .mainQueue(), paidMessageStars([id]), balance) |> take(1)).start(next: { select($0, $1) }))
        case let .shareSubmit(event, peers, threads, comment, entities, mode, schedule, activation):
            let ids = Self.peerIds(peers), selects = share is ChatSelection, now = Self.shareTimestamp(Date().timeIntervalSince1970, context.timeDifference)
            let state = ChatTextRecords.state(comment, .list(entities))
            let threadIds = Dictionary(threads.compactMap { peer, thread in Int64(peer).flatMap { id in Int64(thread.text).map { (EnginePeer.Id(id), $0) } } }) { $1 }
            let forwarded = (share as? ForwardMessagesObject)?.messages ?? []
            let sendsWithoutOpeningChat = mode == "silent" || (mode == "normal" && ids.count > 1)
            let forwardsSeveral = Set(forwarded.map { $0.groupingKey.map(AnyHashable.init) ?? AnyHashable($0.id) }).count > 1
            pendingAction.set((combineLatest(queue: .mainQueue(), restrictions(ids), balance, selects ? .single([:]) : paidMessageStars(ids)) |> take(1)).start(next: { [weak self] rest, balance, paid in
                let blocked = selects ? nil : Self.slowModeFailure(rest.0, unsentIds: rest.1, hasComment: !comment.isEmpty && (self?.outgoingMessageCount(comment: state) ?? 2) > 1, several: sendsWithoutOpeningChat && forwardsSeveral, timestamp: now)
                self?.submit(ids, threadIds: threadIds, comment: state, mode: mode, scheduleTimestamp: schedule ?? 0, activation: activation, prices: paid, blocked: blocked, channels: rest.0.map(\.0), balance: balance) { call.send(event, [$0]) }
            }))
        default: return false
        }
        return true
    }

    private static func peerIds(_ values: [Value]) -> [EnginePeer.Id] { values.compactMap { Int64($0.text).map(EnginePeer.Id.init) } }
    private func outgoingMessageCount(comment: ChatTextInputState) -> Int { (share as? ShareDeliveryObject)?.outgoingMessageCount(comment: comment) ?? (share.messagesCount + commentCount(comment)) }
    private var balance: Signal<Int64?, NoError> { LoomAppDataAccountHooks.balance(context.starsContext) |> take(1) |> map { $0?.balance.value } }

    func display(_ peer: EngineRawPeer, monoforumTitle: String? = nil, presence: PeerStatusStringResult? = nil, autoDeletion: Int32? = nil) -> (title: String, tokenTitle: String, status: String, statusActive: Bool, isForum: Bool, countsTowardLimit: Bool) {
        let title = peer.isMonoForum ? (monoforumTitle ?? peer.displayTitle) : peer.displayTitle
        let active = share.showsPresence && presence?.status.isEmpty == false && presence?.statusColor == activeTheme.colors.accent
        let isForum = peerIsChannelForum(peer) || (peer.groupAccess.canManageDirect && peer.isMonoForum)
        return (title, peer.compactDisplayTitle, share.statusString(peer, presence: presence, autoDeletion: autoDeletion) ?? "", active, isForum, peer.id.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace)
    }

    func strangers(_ remote: [EngineRenderedPeer], query: String) -> [EngineRenderedPeer] {
        let hidden = HiddenChatsContext.context(for: context.account).current
        return remote.filter { ($0.peer?._asPeer()).map { hidden.showsAsStranger($0.id, addressName: $0.addressName, query: query) && canDisplaySharePeer(($0 as? TelegramChannel).map(hiddenChatsStrangerChannel) ?? $0, share: share) } ?? false }
    }

    private func requirePremium(_ peerId: EnginePeer.Id, _ text: String, _ button: String) {
        guard !pickerClosed else { return }
        let actionOrigin = shareAnalyticsContext(context, inherited: origin, restricting: [peerId]), lifetime = actionOrigin.beginPresentation(), consumed = Atomic(value: false)
        analyticsShareJourney?.blocked(.premiumRequired); analyticsForwardJourney?.blocked(.premiumRequired)
        LoomAppUI.toast(text, button: button, for: context.window) { [weak self] _ in
            withExtendedLifetime(lifetime) { if let self, !self.pickerClosed, !consumed.swap(true) { self.context.showPremium(analyticsContext: actionOrigin) } }
        }
    }

    private func showTooltip(_ anchor: String, _ text: String, _ token: String?, _ call: LoomCall) {
        guard let view = call.origin as? any LoomPageView, let rect = tooltipRect(view, anchor, token) else { return }
        LoomTooltip.show(at: .init(view: view, rect: rect), text: text)
    }

    /// The direct page does not say where one token is, so its tooltip is over the whole field.
    private func tooltipRect(_ view: any LoomPageView, _ anchor: String, _ token: String?) -> CGRect? {
        guard let loom = view as? LoomView else { return view.pageRect(id: anchor, skipHidden: false) }
        guard let element = loom.element(id: anchor) else { return nil }
        return element.kind == .tokenField ? token.flatMap(Int64.init).flatMap { loom.tokenRect(element, token: $0) } : loom.rect(of: element)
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

    private func selectRecipient(_ pid: EnginePeer.Id, threadId: Int64?, comment state: ChatTextInputState, activation: String, prices: [EnginePeer.Id: StarsAmount], balance: Int64?, reply: @escaping (String) -> Void) {
        guard !pickerClosed else { reply("cancelled"); return }
        share.withoutSound = false; share.scheduleDate = nil; share.scheduleRepeatPeriod = nil
        let actionOrigin = shareAnalyticsContext(context, inherited: origin, restricting: [pid])
        runRecipientAction(origin: actionOrigin, request: { [weak self] () -> Signal<PerformOutcome, String> in
            guard let self, !self.pickerClosed else { return .single(.cancelled) }
            let run: ([EnginePeer.Id: StarsAmount]) -> Signal<PerformOutcome, String> = { [weak self] paid in
                guard let self, !self.pickerClosed else { return .single(.cancelled) }
                return self.performShare(to: [pid], threadId: threadId, comment: state, sendPaidMessageStars: paid, analyticsContext: actionOrigin, activation: Self.activations[activation])
            }
            guard self.share is ShareDeliveryObject else { return run([:]) }
            return self.confirmPayment(prices, comment: state, origin: actionOrigin, balance: balance, cancelled: .cancelled, perform: run)
        }, onNext: { [weak self] outcome in
            if outcome == .done { self?.success = true } else if outcome == .incomplete { self?.success = false }
            reply(outcome.rawValue)
        }, replyStatus: reply)
    }

    private func submit(_ ids: [EnginePeer.Id], threadIds: [EnginePeer.Id: Int64], comment state: ChatTextInputState, mode: String, scheduleTimestamp: Int, activation: String, prices: [EnginePeer.Id: StarsAmount], blocked: Blocked?, channels: [TelegramChannel], balance: Int64?, reply: @escaping (Value) -> Void) {
        guard !pickerClosed else { reply(.record(["status": .string("cancelled")])); return }
        share.threadIds.merge(threadIds) { $1 }
        share.withoutSound = (mode == "silent")
        share.scheduleDate = (mode == "schedule" && scheduleTimestamp > 0) ? Date(timeIntervalSince1970: TimeInterval(scheduleTimestamp)) : nil
        share.scheduleRepeatPeriod = share.scheduleDate == nil ? nil : scheduleRepeatPeriod
        let submitOrigin = shareAnalyticsContext(context, inherited: origin, restricting: ids)
        runRecipientAction(origin: submitOrigin, request: { [weak self] () -> Signal<Value, String> in
            guard let self, !self.pickerClosed else { return .complete() }
            self.analyticsShareJourney?.retryIfBlocked()
            return submitOrigin.withPresentation {
                if let blocked {
                    if let b = Self.blockers[blocked.blocker] { self.analyticsShareJourney?.blocked(b) }
                    return .single(.record(["status": .string("blocked"), "failedIds": .list(blocked.failedIds.map(Value.string)), "target": .string(blocked.target), "targetId": .string(blocked.targetId), "waitSeconds": blocked.waitSeconds.map { .int(Int($0)) } ?? .null]))
                }
                if let forward = self.share as? ForwardMessagesObject, ids.count > 1 || forward.sendsDirectly, let error = ForwardMessagesObject.pollForwardError(for: forward.messages, to: channels) {
                    self.analyticsForwardJourney?.blocked(.pollRestriction)
                    return .fail(error)
                }
                return self.confirmPayment(prices, comment: state, origin: submitOrigin, balance: balance, cancelled: .record(["status": .string("cancelled")])) { [weak self] paid in
                    guard let self, !self.pickerClosed else { return .complete() }
                    let singleThread = ids.count == 1 ? self.share.threadIds[ids[0]] : nil
                    return self.performShare(to: ids, threadId: singleThread, comment: state, sendPaidMessageStars: paid, analyticsContext: submitOrigin, activation: Self.activations[activation]) |> map { [weak self] result in
                        guard let self else { return .record(["status": .string("cancelled")]) }
                        if result == .done { self.commentAssistant?.close(); self.success = true } else if result == .incomplete { self.success = false }
                        let toast = result == .done && !ids.isEmpty && ![.draftPrepared, .destinationReady].contains(self.deliveryResult) ? self.share.successText : ""
                        return .record(["status": .string(result.rawValue), "toast": .string(toast)])
                    }
                }
            }
        }, onNext: reply, replyStatus: { reply(.record(["status": .string($0)])) })
    }

    private func confirmPayment<Outcome>(_ prices: [EnginePeer.Id: StarsAmount], comment: ChatTextInputState, origin: AnalyticsContext, balance: Int64?, cancelled: Outcome, perform: @escaping ([EnginePeer.Id: StarsAmount]) -> Signal<Outcome, String>) -> Signal<Outcome, String> {
        let perMessage = prices.values.reduce(Int64(0)) { $0 + $1.value }
        let count = outgoingMessageCount(comment: comment)
        guard perMessage > 0, count > 0 else { return perform(prices) }
        let total = perMessage * Int64(count)
        guard let pageClient = screen?.loomView, pageClient.dispatch("paymentQuote", [.int(prices.count), .int(Int(total)), .int(count)]),
              let header = pageClient.value(of: "paymentHeader")?.asString, !header.isEmpty,
              let info = pageClient.value(of: "paymentInfo")?.asString, !info.isEmpty,
              let ok = pageClient.value(of: "paymentButton")?.asString, !ok.isEmpty else { return .single(cancelled) }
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

    private func performShare(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], analyticsContext: AnalyticsContext, activation: AnalyticsForwardPickerJourney.Spec.Activation?) -> Signal<PerformOutcome, String> {
        if let reply = share as? ReplyForwardMessageObject, let peerId = peerIds.first {
            return reply.openReply(to: peerId, threadId: threadId, origin: analyticsContext) |> map { $0 ? .done : .restricted } |> castError(String.self)
        }
        if let forward = share as? ForwardMessagesObject {
            return analyticsContext.withPresentation {
                let ended = analyticsForwardJourney?.beginSubmission(topic: threadId != nil, activation: activation)
                let outcome = analyticsContext.preservingPresentation(forward.performObserved(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars))
                    |> mapToSignal { [weak self] result -> Signal<PerformOutcome, String> in
                        guard let self, !self.pickerClosed else { return .complete() }
                        return analyticsContext.withPresentation {
                            guard let (jr, pr, ok) = Self.forwardResultMap[result] else { self.analyticsForwardJourney?.blocked(.pollRestriction); return .complete() }
                            self.analyticsForwardJourney?.complete(jr); self.deliveryResult = pr; return .single(ok ? .done : .incomplete)
                        }
                    } |> mapError { [weak self] in self?.analyticsForwardJourney?.operationFailed(); return $0 } |> afterDisposed { ended?() }
                return shareFirstResult(outcome, or: .restricted)
            }
        }
        if let delivery = share as? ShareDeliveryObject {
            let restricted = delivery.sharingAnalyticsContext(analyticsContext), journey = analyticsShareJourney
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

    func close() {
        guard !pickerClosed else { return }
        pickerClosed = true
        copyLinkDisposable.dispose()
        origin.withPresentation {
            if deliveryResult == nil { analyticsShareJourney?.cancel(); analyticsForwardJourney?.cancel() }
            recipientAction.close(); commentAssistant?.close()
            if let anchor = mentionAnchor, let view = anchor.superview as? any LoomPageView { commentAssistant?.clearMentions(in: view, anchor: anchor, animated: false) }
            mentionAnchor?.removeFromSuperview(); mentionAnchor = nil
            resultCompletion?(deliveryResult ?? (success ? .dispatched : .cancelled))
            completion?(success)
        }
    }
}
