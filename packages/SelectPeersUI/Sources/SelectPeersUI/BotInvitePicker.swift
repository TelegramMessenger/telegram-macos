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
        title: strings().botInvitePickerTitle,
        status: strings().botInvitePickerRecipientLimitOther(Int(limit), bot.displayTitle),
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
        okTitle: strings().botInvitePickerInvite,
        preventsConcurrentConfirmation: true
    )
    _ = selection.start(next: { [weak window] _ in
        if let window {
            showModalText(for: window, text: strings().botInvitePickerInvitationSent)
        }
    })
}

private func botInviteErrorText(_ error: InviteUsersToBotError) -> String {
    switch error {
    case .invalidUsers:
        return strings().botInvitePickerChooseDifferentPeople
    case .tooManyUsers:
        return strings().botInvitePickerTooManyUsersOther(Int(botInviteRecipientLimit))
    case .notOwner:
        return strings().botInvitePickerOnlyOwner
    case .alreadyStarted:
        return strings().botInvitePickerAlreadyStarted
    case .privacyRestricted:
        return strings().botInvitePickerPrivacyRestricted
    case .rateLimited:
        return strings().botInvitePickerRateLimited
    case .failed:
        return strings().botInvitePickerSendFailed
    }
}
