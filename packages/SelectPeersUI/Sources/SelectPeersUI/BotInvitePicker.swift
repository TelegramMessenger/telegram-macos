import Foundation
import Localization
import TGUIKit
import TelegramCore
import TelegramContext
import SwiftSignalKit
import TelegramUtils

public func presentBotInvitePicker(context: any AccountContextProtocol, window: Window, bot: TelegramUser) {
    guard canInviteUsersToBot(bot) else {
        return
    }

    let limit = Int32(botInviteRecipientLimit)
    let behavior = SelectContactsBehavior(
        settings: [.contacts, .remote, .excludeBots],
        excludePeerIds: [context.peerId, bot.id],
        limit: limit,
        isLookSavedMessage: false
    )
    let selection = selectModalPeers(
        window: window,
        context: context,
        title: L.bot.invitePickerTitle,
        status: L.bot.invitePickerRecipientLimit(Int(limit), bot.displayTitle),
        limit: limit,
        behavior: behavior,
        confirmation: { [weak window] recipients -> Signal<Bool, NoError> in
            guard let window else {
                return .single(false)
            }
            return context.engine.messages.inviteUsersToBot(botPeerId: bot.id, userPeerIds: recipients)
            |> deliverOnMainQueue
            |> map { true }
            |> `catch` { [weak window] error -> Signal<Bool, NoError> in
                if let window {
                    showModalText(for: window, text: botInviteErrorText(error))
                }
                return .single(false)
            }
        },
        okTitle: L.bot.invitePickerInvite,
        preventsConcurrentConfirmation: true
    )
    _ = selection.start(next: { [weak window] _ in
        if let window {
            showModalText(for: window, text: L.bot.invitePickerInvitationSent)
        }
    })
}

private func botInviteErrorText(_ error: InviteUsersToBotError) -> String {
    switch error {
    case .invalidUsers:
        return L.bot.invitePickerChooseDifferentPeople
    case .tooManyUsers:
        return L.bot.invitePickerTooManyUsers(Int(botInviteRecipientLimit))
    case .notOwner:
        return L.bot.invitePickerOnlyOwner
    case .alreadyStarted:
        return L.bot.invitePickerAlreadyStarted
    case .privacyRestricted:
        return L.bot.invitePickerPrivacyRestricted
    case .rateLimited:
        return L.bot.invitePickerRateLimited
    case .failed:
        return L.bot.invitePickerSendFailed
    }
}
