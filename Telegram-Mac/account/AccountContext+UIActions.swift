import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import TGUIKit
import TelegramContext
import AlertsUI
import ChatHistoryModel
import ChatModeTypes
import ComposeUI
import DataUsageUI
import InputDataUI
import PremiumUI
import SelectPeersUI
import SettingsUI
import StarsUI
import TelegramMediaUtils
import TelegramUtils

extension AccountContextBindings {
    var mainViewController: MainViewController {
        return mainController() as! MainViewController
    }
    var entertainmentViewController: EntertainmentViewController {
        return entertainment() as! EntertainmentViewController
    }
}

extension AccountContext {
    var privacy: Signal<AccountPrivacySettings?, NoError> {
        return bindings.mainViewController.settings.privacySettings
    }

    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {
        bindings.mainViewController.settings.updateMessagesPrivacy(noPaidMessages: noPaidMessages, globalSettings: globalSettings)
    }

    func updatePrivacy(_ updated: SelectivePrivacySettings, kind: SelectivePrivacySettingsKind) {
        bindings.mainViewController.settings.updatePrivacy(updated, kind: kind)
    }

    func freezeAlert() {
        LoomScreens.open("passkeys.frozenaccount", context: self, presentation: .modal)
    }

    func presentStarsTopup(peer: EnginePeer, amount: Int64) {
        showStarsTopup(context: self, source: .reactions(peer, amount), for: self.window)
    }

    func presentStarsDisabledAlert() {
        showModalText(for: self.window, text: L.chatReaction.starsDisabled)
    }

    func presentOutOfMemoryWarning(freeSpace: UInt64) {
        showOutOfMemoryWarning(window, freeSpace: freeSpace, context: self)
    }

    func navigateToThread(_ threadId: MessageId, fromId: MessageId) {
        let signal: Signal<ThreadInfo, FetchChannelReplyThreadMessageError> = fetchAndPreloadReplyThreadInfo(context: self, subject: .channelPost(threadId))

        _ = showModalProgress(signal: signal |> take(1), for: self.window).start(next: { [weak self] result in
            guard let context = self else {
                return
            }
            let chatLocation: ChatLocation = .thread(result.message)

            let updatedMode: ReplyThreadMode
            if result.isChannelPost {
                updatedMode = .comments(origin: fromId)
            } else {
                updatedMode = .replies(origin: fromId)
            }
            let controller = ChatController(context: context, chatLocation: chatLocation, mode: .thread(mode: updatedMode), focusTarget: .init(messageId: fromId), initialAction: nil, chatLocationContextHolder: result.contextHolder)

            context.bindings.rootNavigation().push(controller)

        }, error: { error in

        })
    }

    func composeCreateGroup(selectedPeers: Set<PeerId> = Set()) {
        if isFrozen {
            self.freezeAlert()
        } else {
            createGroup(with: self, selectedPeers: selectedPeers)
        }
    }

    func composeCreateChannel() {
        if isFrozen {
            self.freezeAlert()
        } else {
            createChannel(with: self)
        }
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
                        return verifyAlertSignal(for: window, information: L.compose.confirmStartSecretChat(peer.displayTitle)) |> map { $0 == .basic }
                    }
                }
                return verifyAlertSignal(for: window, information: L.peerInfo.confirmAddMembers1(peerIds.count)) |> map { $0 == .basic }
            }
            let select = selectModalPeers(window: window, context: self, title: L.compose.selectSecretChat, limit: 1, confirmation: confirmationImpl)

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
                    self.bindings.rootNavigation().push(ChatController(context: self, chatLocation: .peer(peerId)))
                }
            }, error: { [weak self] error in
                guard let context = self else {
                    return
                }
                switch error {
                case .generic:
                    showModalText(for: context.window, text: L.unscoped.unknownError)
                case .limitExceeded:
                    showModalText(for: context.window, text: L.login.floodWait)
                case let .premiumRequired(peer):
                    showModalText(for: context.window, text: L.chat.secretChatPremiumRequired(peer._asPeer().compactDisplayTitle), button: L.alert.learnMore, callback: { _ in
                        prem(with: PremiumBoardingController(context: context), for: context.window)
                    })
                }
            })
        }
    }
}
