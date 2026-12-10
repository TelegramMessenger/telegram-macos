import Cocoa
import TGUIKit
import TelegramCore
import DateUtils
import Postbox
import SwiftSignalKit
import BasicAlerts
import NoticeModals
import Localization
import HiddenChatHooks
import InputDataUI
import LoomCore
import ShortPeerRow
import LoomTelegram
import TelegramCallsCore
import TelegramContext
import TelegramTheme
import TelegramUtils

enum RecentCallsLoomLibrary {
    struct Call {
        let message: Message
        let messages: [Message]
        let failed: Bool
    }

    struct State {
        let ready: Bool
        let calls: [Call]
        let visibility: FeatureHiddenChatsVisibility
    }

    static func calls(from view: EngineCallList) -> [Call] {
        var calls: [Call] = []
        for item in view.items {
            guard case let .message(message, messages) = item else { continue }
            var failed = false
            let outgoing = !message.flags.contains(.Incoming)
            if let action = message.media.first as? TelegramMediaAction {
                if case let .phoneCall(_, discardReason, _, _) = action.action {
                    var missed = false
                    if let reason = discardReason {
                        switch reason {
                        case .missed, .busy:
                            missed = true
                        default:
                            break
                        }
                    }
                    failed = !outgoing && missed
                } else if case let .conferenceCall(call) = action.action {
                    failed = !outgoing && call.flags.contains(.isMissed)
                }
            }
            calls.append(Call(message: message._asMessage(), messages: messages.map { $0._asMessage() }, failed: failed))
        }
        return calls.reversed()
    }

    static func make(context: any AccountContextProtocol) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let list = context.engine.messages.callList(scope: .all, index: EngineMessage.Index.absoluteUpperBound(), itemCount: 100)
        let state = combineLatest(list, FeatureHiddenChatsHooks.context(for: context.account).visibility) |> map { view, visibility in
            State(ready: true, calls: calls(from: view), visibility: visibility)
        }
        return make(context: context, state: state, call: { call, failed in
            start(call: call, context: context, failed: failed)
        }, delete: { messageIds, forEveryone in
            _ = context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: forEveryone ? .forEveryone : .forLocalPeer).start()
        }, newCall: {
            showNewCallModal(context: context)
        })
    }

    static func make(context: any AccountContextProtocol, state: Signal<State, NoError>, call: @escaping (Call, @escaping (String) -> Void) -> Disposable?, delete: @escaping ([MessageId], Bool) -> Void, newCall: @escaping () -> Void) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.recentCalls])
        let images = LoomPeerAvatars(account: context.account)
        let visible = Atomic<[String: Call]>(value: [:])
        let callDisposable = MetaDisposable()
        libraries.implementSource("recentCalls.state") { _, _, update in
            let disposable = (state |> deliverOnMainQueue).start(next: { state in
                let calls = state.calls.filter { state.visibility.isVisible($0.message.id.peerId) }
                let peers = calls.compactMap { coreMessageMainPeer($0.message) }
                images.update(peers)
                var byId: [String: Call] = [:]
                var records: [Value] = []
                for call in calls {
                    guard let peer = coreMessageMainPeer(call.message) else { continue }
                    let id = identifier(call.message.id)
                    byId[id] = call
                    records.append(record(call, peer: peer, id: id))
                }
                _ = visible.swap(byId)
                update(.record([
                    "ready": .bool(state.ready),
                    "calls": .list(records),
                ]))
            })
            return {
                disposable.dispose()
                callDisposable.set(nil)
            }
        }
        libraries.implementAction("recentCalls.call") { args, loomCall in
            guard let id = args.first?.asString, let item = visible.with({ $0[id] }) else { return }
            let event = args.count > 1 ? args[1].text : ""
            callDisposable.set(call(item, { code in
                if !event.isEmpty {
                    loomCall.send(event, [.string(code)])
                }
            }))
        }
        libraries.implementAction("recentCalls.cancelCall") { _, _ in callDisposable.set(nil) }
        libraries.implementAction("recentCalls.confirmDelete") { args, _ in
            guard args.count == 6, let identifiers = args[0].asList, !identifiers.isEmpty else { return }
            let messageIds = identifiers.compactMap { $0.asString.flatMap(messageId) }
            guard messageIds.count == identifiers.count else { return }
            verifyAlert(for: context.window, header: args[1].text, information: args[2].text, ok: args[3].text, cancel: args[4].text, option: args[5].text, optionIsSelected: true, successHandler: { result in
                delete(messageIds, result == .thrid)
            })
        }
        libraries.implementAction("recentCalls.newCall") { _, _ in newCall() }
        return (libraries, images)
    }

    static func identifier(_ id: MessageId) -> String {
        "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)"
    }

    private static func messageId(_ identifier: String) -> MessageId? {
        let components = identifier.split(separator: "_", omittingEmptySubsequences: false)
        guard components.count == 3, let packedPeer = Int64(components[0]), let namespace = Int32(components[1]), let id = Int32(components[2]) else { return nil }
        let reservedPeer = PeerId(namespace: .max, id: .min)
        let reservedNamespaceOnly = Int64(reservedPeer.namespace._internalGetInt32Value()) << 32
        let maximumPackedPeer = (1 << 59) as Int64
        guard packedPeer == reservedPeer.toInt64() || ((0 ..< maximumPackedPeer).contains(packedPeer) && packedPeer != reservedNamespaceOnly) else { return nil }
        return MessageId(peerId: PeerId(packedPeer), namespace: namespace, id: id)
    }

    private static func extendedMedia(of message: Message) -> Media? {
        if let invoice = message.media.first as? TelegramMediaInvoice, case let .full(media) = invoice.extendedMedia {
            return media
        }
        return message.media.first
    }

    static func record(_ call: Call, peer: Peer, id: String) -> Value {
        let message = call.message
        let messages = call.messages
        let outgoing = messages.first.map { !$0.flags.contains(.Incoming) } ?? false
        var conference = false
        var ended = false
        var durationSeconds: Int32 = 0
        if let action = message.media.first as? TelegramMediaAction, case let .conferenceCall(info) = action.action {
            conference = true
            ended = info.duration != nil
        } else if !call.failed, messages.count == 1, let action = extendedMedia(of: messages[0]) as? TelegramMediaAction, case let .phoneCall(_, _, duration, _) = action.action {
            durationSeconds = duration ?? 0
        }
        let peerId = String(peer.id.toInt64())
        let markWidth = peerStatusControlSize(peer, left: false)?.width
        let leftMarkWidth = peerStatusControlSize(peer, left: true)?.width
        let messageIds: [Value] = messages.map { Value.string(identifier($0.id)) }
        let titleSuffix: String = messages.count > 1 ? " (\(messages.count))" : ""
        let title: String = peer.displayTitle + titleSuffix
        let timestamp: Int32 = (messages.last ?? message).timestamp
        let dateText: String = DateUtils.string(forMessageListDate: timestamp)
        let mark: String = markWidth == nil ? "" : "peerStatus:\(peerId)"
        let markWidthInt: Int = Int(markWidth ?? 16)
        let leftMark: String = leftMarkWidth == nil ? "" : "peerStatus:\(peerId):left"
        let leftMarkWidthValue: Double = Double(leftMarkWidth ?? 0)
        let trust: String = peerTrustLabel(peer) ?? ""
        let fields: [String: Value] = [
            "id": .string(id),
            "messageIds": .list(messageIds),
            "title": .string(title),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "outgoing": .bool(outgoing),
            "durationSeconds": .int(Int(durationSeconds)),
            "failed": .bool(call.failed),
            "date": .string(dateText),
            "conference": .bool(conference),
            "ended": .bool(ended),
            "peerName": .string(peer.compactDisplayTitle),
            "mark": .string(mark),
            "markWidth": .int(markWidthInt),
            "leftMark": .string(leftMark),
            "leftMarkWidth": .double(leftMarkWidthValue),
            "trust": .string(trust),
        ]
        return .record(fields)
    }

    private static func hasPeerStatusControl(_ peer: Peer, left: Bool) -> Bool {
        (peer.isVerified || peer.isScam || peer.isFake || peer.isPremium || peer.emojiStatus != nil) && !left || (left && peer.verificationIconFileId != nil)
    }

    private static func peerStatusControlSize(_ peer: Peer, left: Bool) -> NSSize? {
        guard hasPeerStatusControl(peer, left: left) else { return nil }
        var addition: NSSize = .zero
        if peer.isScam || peer.isFake {
            addition.width += 20
        }
        if peer.isVerified && peer.emojiStatus != nil, !left {
            addition.width += 18
        }
        return NSMakeSize(16 + addition.width, 16 + addition.height)
    }

    private static func peerTrustLabel(_ peer: Peer) -> String? {
        if peer.isScam {
            return L.voiceOver.commonScam
        }
        if peer.isFake {
            return L.voiceOver.commonFake
        }
        if peer.isVerified || peer.verificationIconFileId != nil {
            return L.voiceOver.commonVerified
        }
        return nil
    }

    static func start(call: Call, context: any AccountContextProtocol, failed: @escaping (String) -> Void) -> Disposable? {
        let messageId = call.message.id
        if let action = call.message.media.first as? TelegramMediaAction, case let .conferenceCall(conference) = action.action {
            if conference.duration != nil {
                return nil
            }
            let join = MetaDisposable()
            let info = showModalProgress(signal: context.engine.peers.joinCallInvitationInformation(messageId: messageId), for: context.window).startStandalone(next: { info in
                join.set((AppActions.perform(.phoneCallRequestOrJoinConferenceCall, context, (.init(id: info.id, accessHash: info.accessHash, participantCount: info.totalMemberCount, streamDcId: nil, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, recordingStartTimestamp: nil, sortAscending: false, defaultParticipantsAreMuted: nil, messagesAreEnabled: nil, isVideoEnabled: false, unmutedVideoLimit: 0, isStream: false, isCreator: false, defaultSendAs: context.peerId), .message(id: messageId))) ?? .single(.fail)).start(next: { result in
                    switch result {
                    case let .samePeer(callContext), let .success(callContext):
                        PhoneCallUIHooks.shared.applyGroupCallResult(context.sharedContext, callContext)
                    default:
                        failed("failed")
                    }
                }))
            }, error: { error in
                switch error {
                case .flood:
                    failed("flood")
                case .generic:
                    failed("generic")
                case .doesNotExist:
                    failed("doesNotExist")
                }
            })
            let disposables = DisposableSet()
            disposables.add(join)
            disposables.add(info)
            return disposables
        }
        guard let peer = coreMessageMainPeer(call.message) else { return nil }
        return (phoneCall(context: context, peerId: peer.id) |> deliverOnMainQueue).start(next: { result in
            applyUIPCallResult(context, result)
        })
    }
}

public func showNewCallModal(context: any AccountContextProtocol) {
    let window = context.window

    let limit = context.appConfiguration.getGeneralValue("conference_call_size_limit", orElse: 10)

    let signal = ((AppActions.perform(.phoneCallSelectNewCallPeers, context, (window, L.call.groupCall, limit, L.recentCalls.newCallLink, { [weak window] in
        closeAllModals(window: window)
        _ = showModalProgress(signal: context.engine.calls.createConferenceCall(), for: context.window).startStandalone(next: { groupCall in
            if let environment = InputDataUIHooks.shared.loomEnvironment(theme),
               let controller = LoomScreens.controller(
                   "calls.groupinvitelink",
                   environment: environment,
                   account: context,
                   state: [
                       "link": .string(groupCall.link),
                       "shareMode": .bool(false),
                       "canRevoke": .bool(groupCall.callInfo.isCreator),
                   ],
                   native: ["call": groupCall, "presentation": theme]
               ) as? ModalViewController {
                showModal(with: controller, for: context.window)
            }
        })
    }, L.recentCalls.newCallOK)) ?? .complete()) |> castError(CreateConferenceCallError.self) |> mapToSignal { peerIds -> Signal<(GroupCallInfo, [PeerId]), CreateConferenceCallError> in
        return context.engine.calls.createConferenceCall() |> map {
            return ($0.callInfo, peerIds)
        } |> deliverOnMainQueue
    })

    _ = signal.startStandalone(next: { info, peerIds in
        _ = (AppActions.perform(.phoneCallRequestOrJoinConferenceCall, context, (info, .id(id: info.id, accessHash: info.accessHash))) ?? .single(.fail)).start(next: { result in
            switch result {
            case let .samePeer(callContext), let .success(callContext):
                PhoneCallUIHooks.shared.applyGroupCallResult(context.sharedContext, callContext)
                for peerId in peerIds {
                    _ = callContext.call.invitePeer(peerId, isVideo: false)
                }
            default:
                alert(for: context.window, info: L.error.anError)
            }
        })
    }, error: { [weak window] error in
        guard let window else {
            return
        }
        switch error {
        case .generic:
            showCallTextNotice(for: window, text: L.unscoped.unknownError)
        }
    })
}
