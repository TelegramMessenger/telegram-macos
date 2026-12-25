import FeatureNavigation
import LoomUI
import ChatUI
import LockdownDialogs
import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext
import ChatHistoryModel
import ChatModeTypes
import ChatListUI
import DataUsageUI
import InputDataUI
import TelegramCoreBackend
import SettingsUI
import StarsUI
import TelegramMedia
import TelegramUtils

extension AccountContextBindings {
    var mainViewController: MainShellSession? {
        return MainShellSession.binding(mainController())
    }
    var entertainmentViewController: LoomScreenHost {
        return entertainment() as! LoomScreenHost
    }
}

extension AccountContext {
    var privacy: Signal<AccountPrivacySettings?, NoError> {
        return bindings.mainViewController?.settingsRoot?.privacySettings ?? .single(nil)
    }

    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {
        bindings.mainViewController?.settingsRoot?.updateMessagesPrivacy(noPaidMessages: noPaidMessages, globalSettings: globalSettings)
    }

    func updatePrivacy(_ updated: SelectivePrivacySettings, kind: SelectivePrivacySettingsKind) {
        bindings.mainViewController?.settingsRoot?.updatePrivacy(updated, kind: kind)
    }

    func freezeAlert() {
        LoomScreens.open("passkeys.frozenaccount", context: self, presentation: .modal)
    }

    func presentOutOfMemoryWarning(freeSpace: UInt64) {
        showOutOfMemoryWarning(freeSpace: freeSpace, context: self)
    }

    func navigateToThread(_ threadId: MessageId, fromId: MessageId) {
        let signal = fetchAndPreloadReplyThreadInfo(context: self, subject: .channelPost(threadId))
        _ = withLoomSpinner(signal |> take(1), progress: LoomSpinnerBinding.current, window: window).start(next: { [weak self] result in
            self?.pushReplyThread(result, fromId: fromId)
        })
    }

    func pushReplyThread(_ result: ThreadInfo, fromId: MessageId) {
        let mode: ReplyThreadMode = result.isChannelPost ? .comments(origin: fromId) : .replies(origin: fromId)
        LoomScreens.open("chat.screen", context: self, native: ["location": ChatLocation.thread(result.message), "mode": ChatMode.thread(mode: mode), "focus": ChatFocusTarget(messageId: fromId) as Any, "holder": result.contextHolder as Any], presentation: .push)
    }

    func composeCreateGroup(selectedPeers: Set<PeerId> = Set()) {
        guard !isFrozen else { return freezeAlert() }
        createGroup(with: self, selectedPeers: selectedPeers)
    }

    func composeCreateChannel() {
        guard !isFrozen else { return freezeAlert() }
        createChannel(with: self)
    }

    func composeCreateSecretChat() {
        if isFrozen {
            self.freezeAlert()
        } else {
            let account = self.account
            let window = self.window
            let engine = self.engine
            let confirmationImpl: ([PeerId]) -> Signal<Bool, NoError> = { peerIds in
                if let first = peerIds.first, peerIds.count == 1 {
                    return account.postbox.loadedPeerWithId(first) |> deliverOnMainQueue |> mapToSignal { peer in
                        return LoomAppUI.confirmed(L.compose.confirmStartSecretChat(peer.displayTitle), for: window)
                    }
                }
                return LoomAppUI.confirmed(L.peerInfo.confirmAddMembers1(peerIds.count), for: window)
            }
            let select = LoomPeerPicker.present(window: window, context: self, title: L.compose.selectSecretChat, limit: 1, confirmation: confirmationImpl)

            let authorized = select |> mapToSignal { peerIds -> Signal<PeerId, NoError> in
                guard let peerId = peerIds.first else { return .complete() }
                return confirmLockdownChatSignal(context: self, peerId: peerId, scope: .extended) |> mapToSignal { confirmed in
                    confirmed ? .single(peerId) : .complete()
                }
            }
            let create = authorized |> castError(CreateSecretChatError.self) |> mapToSignal { peerId in
                return engine.peers.createSecretChat(peerId: peerId)
            } |> deliverOnMainQueue

            _ = create.start(next: { [weak self] peerId in
                guard let `self` = self else { return }
                confirmLockdownChat(context: self, peerId: peerId, scope: .extended) { [weak self] in
                    guard let self else { return }
                    LoomScreens.open("chat.screen", context: self, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .push)
                }
            }, error: { [weak self] error in
                guard let context = self else {
                    return
                }
                switch error {
                case .generic:
                    LoomAppUI.toast(L.unscoped.unknownError, for: context.window)
                case .limitExceeded:
                    LoomAppUI.toast(L.login.floodWait, for: context.window)
                case let .premiumRequired(peer):
                    LoomAppUI.toast(L.chat.secretChatPremiumRequired(peer._asPeer().compactDisplayTitle), button: L.alert.learnMore, for: context.window, callback: { _ in
                        context.showPremium()
                    })
                }
            })
        }
    }
}
