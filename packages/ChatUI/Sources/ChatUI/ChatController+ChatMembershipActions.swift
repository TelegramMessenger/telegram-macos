import InAppSettings
import ChatCore
import Foundation; import LoomUI; import PlatformServices
import Postbox
import SwiftSignalKit
import LockdownDialogs
import InputDataUI
import LoomCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramCore

extension ChatController {
    func installChatMembershipActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        chatInteraction.showDeleterSetup = { [weak self] in
            guard let self, let peer = self.chatInteraction.peer else { return nil }
            let seconds = self.chatInteraction.presentation.messageSecretTimeout?.timeout?.effectiveValue
            let plan = ChatMembershipPresentation.plan([
                "kind": .string("deleteTimer"), "canSet": .bool(peer.canManageDestructTimer),
                "seconds": seconds.map { .int(Int($0)) } ?? .null
            ])
            if plan?["action"]?.asString == "tooltip" { return plan?["text"]?.asString }
            if plan?["action"]?.asString == "settings", let modal = LoomScreens.modal("settings.chatautodelete", context: context, state: ["onlyDelete": .bool(true), "peerId": .string(String(peer.id.toInt64()))]) {
                LoomScreens.present(modal, for: context.window)
            }
            return nil
        }

        chatInteraction.toggleNotifications = { [weak self] isMuted in
            guard let self else {
                return
            }
            let peerId = self.chatInteraction.presentation.peer?.associatedPeerId ?? self.chatLocation.peerId
            if isMuted == nil || isMuted == true {
                _ = PeerMuteRules.toggle(context.engine, peerId: peerId, threadId: self.chatLocation.threadId).start()
            } else if let environment = InputDataUIHooks.loomEnvironment(theme) {
                LoomScreens.present("chat.notifications.mute", environment: environment, account: context, for: context.window, native: ["presentation": theme], onResult: { [weak self] result in
                    guard let seconds = result.asInt else { return }
                    _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: self?.chatLocation.threadId, muteInterval: PeerMuteRules.Change(seconds: seconds).muteInterval).start()
                })
            }
        }

        chatInteraction.removeAndCloseChat = { [weak self] in
            let progress = LoomSpinnerBinding.current
            if let strongSelf = self, let window = strongSelf.window {
                confirmLockdownDestructiveAction(for: window, scope: .extended, title: L.confirm.delete, information: strongSelf.chatInteraction.peer?.compactDisplayTitle ?? L.confirm.delete, action: L.confirm.delete) { [weak strongSelf] confirmed in
                    guard confirmed, let strongSelf else { return }
                    _ = withLoomSpinner(context.engine.peers.removePeerChat(peerId: strongSelf.chatInteraction.peerId, reportChatSpam: false), progress: progress, window: window).start(next: { [weak strongSelf] in
                        strongSelf?.navigationController?.close()
                    })
                }
            }
        }

        chatInteraction.joinChannel = { [weak self] in
            guard let self else { return }
            if self.chatInteraction.hiddenChatsFloor != nil {
                self.releaseHiddenChat()
                return
            }
            let analyticsContext = self.chatInteraction.captureAnalyticsContext()
            joinChannel(context: context, peerId: peerId, analyticsContext: analyticsContext)
        }

        chatInteraction.returnGroup = { [weak self] in
            guard let self, let window = self.window else { return }
            let analyticsContext = self.chatInteraction.captureAnalyticsContext()
            _ = withLoomSpinner(context.engine.peers.addGroupMember(peerId: peerId, memberId: context.peerId), progress: LoomSpinnerBinding.current, window: window).start(error: { error in
                let refusal: JoinChannelError
                switch error {
                case .tooManyChannels: refusal = .tooMuchJoined
                case .groupFull: refusal = .tooMuchUsers
                case .generic, .privacy, .notMutualContact: refusal = .generic
                }
                presentJoinChannelError(refusal, context: context, analyticsContext: analyticsContext)
            })
        }

        chatInteraction.joinGroupCall = { [weak self] activeCall, joinHash in
            guard let self else { return }
            let groupCall = self.chatInteraction.presentation.groupCall
            let currentCall = groupCall?.activeCall == nil ? nil : activeCall
            let joinPeer = groupCall?.callJoinPeerId
            let plan = ChatMembershipPresentation.plan([
                "kind": .string("groupCall"), "active": .bool(currentCall != nil),
                "stream": .bool(groupCall?.data?.info?.isStream == true), "hasIdentity": .bool(joinPeer != nil),
                "canStart": .bool(self.chatInteraction.peer?.groupAccess.canMakeVoiceChat == true)
            ])
            if let currentCall {
                let join = self.groupCallJoiner(currentCall, peerId: peerId, info: groupCall?.data?.info, joinHash: joinHash)
                switch plan?["action"]?.asString {
                case "joinSelf":
                    join(context.account.peerId, nil, false)
                case "joinAs":
                    if let joinPeer { join(joinPeer, nil, false) }
                case "pickIdentity":
                    ChatNavigationHooks.selectGroupCallJoiner(context, peerId, join)
                default:
                    break
                }
            } else if plan?["action"] == .string("start"), let spec = plan?["spec"] {
                LoomAsk.present(for: context.window, spec: spec, appName: appName, images: nil) { answer in
                    guard case let .record(result) = answer, result["ok"] == .bool(true) else { return }
                    ChatUIHooks.createVoiceChat(context, peerId, false)
                }
            }
        }

        chatInteraction.openScheduledMessages = { [weak self] in
            self?.openScheduledChat()
        }

        chatInteraction.openBank = { card in
            _ = withLoomSpinner(context.engine.payments.getBankCardInfo(cardNumber: card), progress: LoomSpinnerBinding.current, window: context.window).start(next: { info in
                if let info = info {
                    LoomScreens.present("input.values", context: context, state: ["promptTitle": .record(["text": .string(info.title)]), "values": .list(info.urls.map { .record(["title": .string($0.title)]) })]) {
                        if let i = $0.asInt, info.urls.indices.contains(i) { LinkHooks.openExternalLink(info.urls[i].url, false) }
                    }
                }
            })
        }
    }
}

private enum ChatMembershipPresentation {
    private static let document = ChatPresentationDocument("chat.membership.presentation", bundle: .module)

    static func plan(_ facts: [String: Value]) -> LoomRecord? {
        guard case let .record(plan)? = document.format(.record(facts)) else { return nil }
        return plan
    }
}
